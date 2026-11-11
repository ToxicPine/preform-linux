//! Dental selections replace only the fields edited by the original workflow.
const std = @import("std");
const qt = @import("libqt6zig");
const documents = @import("../../presets/document.zig");
const allocator = std.heap.c_allocator;
pub const Document = documents.Document;

pub const Material = union(enum) {
    profile: qt.QUuid,
    builtin: struct { name: []const u8, version: u32, print_setting: []const u8 },
};
pub const Edit = struct {
    id: qt.QUuid,
    template_id: qt.QUuid,
    name: []const u8,
    material: Material,
    thickness: @import("../card.zig").Thickness,
    bp2: bool,
    orientation: @import("orientation.zig").Settings,
    supports: ?@import("supports.zig").Settings,
};

/// Inputs are borrowed. Referenced settings are inlined from their resolved
/// snapshots, so saving never changes the template or its referenced files.
pub fn build(source: Document, edit: Edit) !qt.QVariant {
    var root = try Map.init(source.data);
    defer root.deinit();
    var global = try Map.init(source.global);
    defer global.deinit();
    var model = try Map.init(source.model);
    defer model.deinit();
    try root.uuid("id", edit.id);
    try root.uuid("templateId", edit.template_id);
    try root.put("name", qt.QVariant.new24(edit.name));

    var material: Map = .{};
    defer material.deinit();
    switch (edit.material) {
        .profile => |id| {
            // The native writer uses a QUuid variant here, unlike the document's
            // top-level identity strings. Qt's JSON writer serializes both.
            try material.put("uuid", qt.QVariant.new29(id));
        },
        .builtin => |value| {
            var kind: Map = .{};
            defer kind.deinit();
            try kind.put("name", qt.QVariant.new24(value.name));
            try kind.put("version", qt.QVariant.new5(value.version));
            try material.put("type", kind.variant());
            try material.put("print_setting", qt.QVariant.new24(value.print_setting));
            try material.put("thickness_mm", switch (edit.thickness) {
                .adaptive => qt.QVariant.new24("adaptive"),
                .mm => |value_mm| qt.QVariant.new9(value_mm),
            });
        },
    }
    try global.put("material", material.variant());
    try global.put("bp2_optimized", qt.QVariant.new8(edit.bp2));

    var orientation = model.child("orientation");
    defer orientation.deinit();
    try orientation.put("normalize", qt.QVariant.new8(edit.orientation.enabled));
    // OrientationStep's native settings always select the Arch normalizer.
    try orientation.put("type", qt.QVariant.new24("Arch"));
    var rotation: [3]qt.QVariant = undefined;
    for (edit.orientation.rotation, &rotation) |angle, *value| value.* = qt.QVariant.new9(angle);
    defer for (rotation) |value| value.delete();
    try orientation.put("tilt_user_deg", qt.QVariant.new20(&rotation));
    try model.put("orientation", orientation.variant());

    if (edit.supports) |value| {
        const raft: []const u8 = switch (value.raft) {
            0 => "FULL_RAFT",
            1 => "MINI_RAFTS",
            2 => "NONE",
            else => return error.InvalidPresetRaftType,
        };
        var supports = model.child("support_settings");
        defer supports.deinit();
        try supports.put("raft_type", qt.QVariant.new24(raft));
        try supports.put("raft_label_enabled", qt.QVariant.new8(value.label));
        try supports.put("breakaway_structure_enabled", qt.QVariant.new8(value.breakaway));
        try supports.put("density", qt.QVariant.new9(value.density));
        try supports.put("touchpoint_size_mm", qt.QVariant.new9(value.point));
        try supports.put("internal_supports_enabled", qt.QVariant.new8(value.internal));
        try supports.put("bundled_supports_enabled", qt.QVariant.new8(value.bundled));
        try model.put("support_settings", supports.variant());
    } else model.remove("support_settings");

    try root.put("GlobalSettings", global.variant());
    try root.put("ModelSettings", model.variant());
    return root.variant();
}

const Map = struct {
    values: std.array_hash_map.String(qt.QVariant) = .empty,

    fn init(value: qt.QVariant) !Map {
        if (value.typeId() != qt.qmetatype_enums.Type.QVariantMap) return error.UnresolvedPresetSettings;
        return .{ .values = value.toMap(allocator) };
    }
    fn child(self: *const Map, key: []const u8) Map {
        // QVariant::toMap yields an empty map for absent/scalar template fields.
        return .{ .values = if (self.values.get(key)) |value| value.toMap(allocator) else .empty };
    }
    fn deinit(self: *Map) void {
        for (self.values.keys()) |key| allocator.free(key);
        for (self.values.values()) |value| value.delete();
        self.values.deinit(allocator);
    }
    /// Consumes the value, including on allocation failure.
    fn put(self: *Map, key: []const u8, value: qt.QVariant) !void {
        errdefer value.delete();
        if (self.values.getPtr(key)) |previous| {
            previous.delete();
            previous.* = value;
        } else {
            const owned = try allocator.dupe(u8, key);
            errdefer allocator.free(owned);
            try self.values.put(allocator, owned, value);
        }
    }
    fn uuid(self: *Map, key: []const u8, id: qt.QUuid) !void {
        const text = id.toString(allocator);
        defer allocator.free(text);
        try self.put(key, qt.QVariant.new24(text));
    }
    fn remove(self: *Map, key: []const u8) void {
        const entry = self.values.fetchOrderedRemove(key) orelse return;
        allocator.free(entry.key);
        entry.value.delete();
    }
    fn variant(self: *const Map) qt.QVariant {
        return qt.QVariant.new22(allocator, self.values);
    }
};
