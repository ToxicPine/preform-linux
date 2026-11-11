//! Original display fields over saved scene history, independent of Qt indexes.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const display = @import("data.zig");
const snapshots = @import("snapshot.zig");
const allocator = std.heap.c_allocator;

pub const Id = [16]u8;
pub const Row = struct {
    id: Id,
    kind: display.Kind,
    fields: qt.QVariant,
    children: std.ArrayList(Row) = .empty,

    pub fn deinit(self: *Row) void {
        for (self.children.items) |*child| child.deinit();
        self.children.deinit(allocator);
        self.fields.delete();
    }

    pub fn volume(provider: qt.QObject, index: i32, show_edits: bool) !Row {
        const snapshot = try snapshots.Snapshot.read(provider, index);
        defer snapshot.deinit();
        const active_index = provider.property("activeBuildVolumeIndex");
        defer active_index.delete();
        const active = index == active_index.toInt();
        var fields: Fields = .{};
        defer fields.deinit();
        try fields.put("name", try snapshots.volumeName(provider, index));
        // This still follows the volume's device model. The original derives
        // B-model presentation from the scene profile's required capabilities.
        const name = try qml.gadgetProperty(snapshot.printer, "productNameString");
        defer name.delete();
        const text = name.toString(allocator);
        defer allocator.free(text);
        // QString::section(' ', ..., SectionSkipEmpty) in the original updater.
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        try fields.put("printerFamilyName", qt.QVariant.new24(words.next() orelse ""));
        var model: std.ArrayList(u8) = .empty;
        defer model.deinit(allocator);
        while (words.next()) |word| {
            if (model.items.len != 0) try model.append(allocator, ' ');
            try model.appendSlice(allocator, word);
        }
        try fields.put("printerModelName", qt.QVariant.new24(model.items));
        const knobs_value = snapshot.scene.property("material_SceneKnobs");
        defer knobs_value.delete();
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(knobs_value.constData() orelse return error.MissingProjectMaterialKnobs)));
        const knobs = qt.QObject{ .ptr = @ptrCast(pointer.* orelse return error.MissingProjectMaterialKnobs) };
        try fields.put("materialName", knobs.property("identifier_materialName"));
        try fields.put("materialCode", knobs.property("identifier_materialCode"));
        try fields.put("numberOfParts", snapshot.scene.property("modelCount"));
        try fields.put("numberOfVisibleParts", snapshot.scene.property("visibleModelCount"));
        try fields.put("active", qt.QVariant.new8(active));
        var result: Row = .{ .id = @splat(0), .kind = .volume, .fields = fields.variant() };
        errdefer result.deinit();
        try appendItems(&result.children, snapshot.items, active, show_edits);
        return result;
    }

    fn item(input: qt.QVariant, active: bool, show_edits: bool) anyerror!Row {
        var raw = try Fields.parse(input);
        defer raw.deinit();
        const children_value = try raw.get("children");
        const children = children_value.toList(allocator);
        defer allocator.free(children);
        defer for (children) |child| child.delete();
        const edits_value = try raw.get("edits");
        const edits = edits_value.toList(allocator);
        defer allocator.free(edits);
        defer for (edits) |edit| edit.delete();
        const group = (try raw.get("kind")).toInt() == 1;
        const geometry = (try raw.get("geometryKind")).toInt();
        var fields: Fields = .{};
        defer fields.deinit();
        inline for (.{ "name", "selected", "locking" }) |name| try fields.copy(name, try raw.get(name));
        const id = try raw.get("id");
        try fields.copy("modelId", id);
        try fields.put("type", qt.QVariant.new4(if (geometry == 0) 2 else if (geometry == 1) 3 else if (group) 1 else 0));
        try fields.put("hidden", qt.QVariant.new8(!(try raw.get("visible")).toBool()));
        try fields.put("active", qt.QVariant.new8(active));
        try fields.put("outOfBuildVolume", qt.QVariant.new8(!(try raw.get("inside")).toBool()));
        try fields.put("numChildren", qt.QVariant.new4(@intCast(children.len)));
        try fields.put("hasEdits", qt.QVariant.new8(show_edits and edits.len != 0));
        var subtree: std.ArrayList(qt.QVariant) = .empty;
        defer subtree.deinit(allocator);
        defer for (subtree.items) |entry| entry.delete();
        if (group) {
            for (children) |child| {
                var child_fields = try Fields.parse(child);
                defer child_fields.deinit();
                const child_id = qt.QVariant.new3(try child_fields.get("id"));
                errdefer child_id.delete();
                try subtree.append(allocator, child_id);
            }
        } else {
            const own_id = qt.QVariant.new3(id);
            errdefer own_id.delete();
            try subtree.append(allocator, own_id);
        }
        try fields.put("subTreeModelIds", qt.QVariant.new20(subtree.items));
        var result: Row = .{ .id = try uuid(id), .kind = .item, .fields = fields.variant() };
        errdefer result.deinit();
        try appendItems(&result.children, children_value, active, show_edits);
        if (show_edits) for (edits, 0..) |edit, index| {
            var next = try meshEdit(edit, id, active, !(try raw.get("visible")).toBool(), index + 1 == edits.len);
            errdefer next.deinit();
            try result.children.append(allocator, next);
        };
        return result;
    }

    fn meshEdit(input: qt.QVariant, model_id: qt.QVariant, active: bool, hidden: bool, last: bool) !Row {
        var raw = try Fields.parse(input);
        defer raw.deinit();
        var fields: Fields = .{};
        defer fields.deinit();
        const id = try raw.get("id");
        const kind = try raw.get("kind");
        const text = try raw.get("text");
        try fields.copy("editId", id);
        try fields.copy("modelId", model_id);
        try fields.copy("kind", kind);
        const value = text.toString(allocator);
        defer allocator.free(value);
        if (value.len == 0 and kind.toInt() != 0) {
            const fallback = qt.QObject.tr(allocator, switch (kind.toInt()) {
                1 => "Hole",
                2 => "Hollow",
                3 => "Texture",
                else => return error.UnexpectedProjectMeshEditKind,
            });
            defer allocator.free(fallback);
            try fields.put("text", qt.QVariant.new24(fallback));
        } else try fields.copy("text", text);
        try fields.put("active", qt.QVariant.new8(active));
        try fields.put("hidden", qt.QVariant.new8(hidden));
        try fields.put("isLast", qt.QVariant.new8(last));
        return .{ .id = try uuid(id), .kind = .edit, .fields = fields.variant() };
    }
};

fn appendItems(result: *std.ArrayList(Row), input: qt.QVariant, active: bool, show_edits: bool) !void {
    const items = input.toList(allocator);
    defer allocator.free(items);
    defer for (items) |entry| entry.delete();
    for (items) |entry| {
        var next = try Row.item(entry, active, show_edits);
        errdefer next.deinit();
        try result.append(allocator, next);
    }
}

fn uuid(value: qt.QVariant) !Id {
    if (value.typeId() != qt.qmetatype_enums.Type.QUuid) return error.ExpectedProjectRowUuid;
    return @as(*const Id, @ptrCast(value.constData() orelse return error.MissingProjectRowUuid)).*;
}

const Fields = struct {
    values: std.array_hash_map.String(qt.QVariant) = .{},
    owned_keys: bool = false,

    fn parse(input: qt.QVariant) !Fields {
        if (input.typeId() != qt.qmetatype_enums.Type.QVariantMap) return error.ExpectedProjectRowFields;
        return .{ .values = input.toMap(allocator), .owned_keys = true };
    }
    fn deinit(self: *Fields) void {
        for (self.values.values()) |value| value.delete();
        if (self.owned_keys) for (self.values.keys()) |key| allocator.free(key);
        self.values.deinit(allocator);
    }
    fn get(self: *const Fields, name: []const u8) !qt.QVariant {
        return self.values.get(name) orelse error.MissingProjectRowField;
    }
    fn put(self: *Fields, name: []const u8, value: qt.QVariant) !void {
        errdefer value.delete();
        try self.values.put(allocator, name, value);
    }
    fn copy(self: *Fields, name: []const u8, source: qt.QVariant) !void {
        try self.put(name, qt.QVariant.new3(source));
    }
    fn variant(self: *const Fields) qt.QVariant {
        return qt.QVariant.new22(allocator, self.values);
    }
};
