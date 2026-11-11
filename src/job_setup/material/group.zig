//! Original grouped material cards: version union, shade filtering and fallback.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const material = @import("card.zig");
const versions = @import("version.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Group);
const ShadeObject = qml.Object(Shade);
const Type = qt.qmetatype_enums.Type;

pub fn register() !void {
    try ShadeObject.registerUncreatable("UI.JobSetup", "GroupedMaterialModel");
    try Object.registerUncreatable("UI.JobSetup", "MaterialGroupCardModel");
}

pub fn from(object: qt.QObject) !*Group {
    if (!object.inherits("MaterialGroupCardModel")) return error.ExpectedMaterialGroup;
    return Object.from(object);
}

pub fn clone(parent: qt.QObject, source: *Group) !*Group {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    material.copyPresentation(&self.base, &source.base);
    for (source.shades.items) |input| {
        const shade = ShadeObject.from(try ShadeObject.create(object));
        shade.name.delete();
        shade.droplet.delete();
        shade.name = qt.QVariant.new3(input.name);
        shade.droplet = qt.QVariant.new3(input.droplet);
        for (input.versions.items) |version| try shade.versions.append(allocator, try versions.clone(shade.object, version));
        try self.appendShade(shade);
    }
    std.mem.sort(*versions.Version, self.base.versions.items, {}, lessThan);
    self.shade_index = source.shade_index;
    self.base.index = source.base.index;
    return self;
}

/// Shade presentation, family ordering and machine filtering are caller policy.
/// Version comparison and labels always come from the SDK's native identity.
pub fn create(parent: qt.QObject, input: qt.QVariant, presentation: qt.QVariant, selected: qt.QVariant) !*Group {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try material.present(&self.base, presentation);
    const entries = input.toList(allocator);
    defer allocator.free(entries);
    defer for (entries) |entry| entry.delete();
    if (entries.len == 0) return error.ExpectedMaterialShades;
    for (entries) |entry| {
        var fields = entry.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        if (fields.count() != 3) return error.InvalidMaterialShade;
        const name = fields.get("materialShade") orelse return error.InvalidMaterialShade;
        const droplet = fields.get("dropletUrl") orelse return error.InvalidMaterialShade;
        const profiles = fields.get("profiles") orelse return error.InvalidMaterialShade;
        if (name.typeId() != Type.QString or (droplet.typeId() != Type.QString and droplet.typeId() != Type.QUrl) or profiles.typeId() != Type.QVariantList)
            return error.InvalidMaterialShade;
        const shade = ShadeObject.from(try ShadeObject.create(object));
        shade.name.delete();
        shade.name = qt.QVariant.new3(name);
        const url = qt.QVariant.new3(droplet);
        if (!url.convert2(Type.QUrl)) {
            url.delete();
            return error.InvalidMaterialShade;
        }
        shade.droplet.delete();
        shade.droplet = url;
        try material.appendVersions(shade.object, &shade.versions, profiles);
        const code = shade.versions.items[0].code.toString(allocator);
        defer allocator.free(code);
        if (std.mem.eql(u8, code, "FLOPEN01")) return error.OpenMaterialCannotBeGrouped;
        for (self.shades.items) |previous| {
            const other = previous.versions.items[0].code.toString(allocator);
            defer allocator.free(other);
            if (std.mem.eql(u8, code[0..6], other[0..6])) return error.DuplicateMaterialShadeFamily;
        }
        try self.appendShade(shade);
    }
    std.mem.sort(*versions.Version, self.base.versions.items, {}, lessThan);
    const code = selected.toString(allocator);
    defer allocator.free(code);
    var chosen = self.shades.items[0].versions.items[0];
    if (code.len > 0) {
        var found = false;
        outer: for (self.shades.items, 0..) |shade, index| for (shade.versions.items) |version| {
            const candidate = version.code.toString(allocator);
            defer allocator.free(candidate);
            if (std.mem.eql(u8, candidate, code)) {
                self.shade_index = index;
                chosen = version;
                found = true;
                break :outer;
            }
        };
        if (!found) return error.UnknownMaterialCardVersion;
    }
    for (self.base.versions.items, 0..) |version, index| if (version.number.eql(chosen.number)) {
        self.base.index = @intCast(index);
        break;
    };
    return self;
}
fn lessThan(_: void, a: *versions.Version, b: *versions.Version) bool {
    return versions.Number.lessThan({}, a.number, b.number);
}

const Shade = struct {
    object: qt.QObject,
    name: qt.QVariant,
    droplet: qt.QVariant,
    versions: std.ArrayList(*versions.Version) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ .{ "materialShade", "QString" }, .{ "dropletUrl", "QUrl" } }) |field| {
            const property = builder.addProperty(field[0], field[1]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Shade {
        const self = try allocator.create(Shade);
        const url = qt.QMetaType.new4(Type.QUrl);
        defer url.delete();
        self.* = .{ .object = object, .name = qt.QVariant.new24(""), .droplet = qt.QVariant.new2(url) };
        return self;
    }
    pub fn deinit(self: *Shade) void {
        self.name.delete();
        self.droplet.delete();
        self.versions.deinit(allocator);
        allocator.destroy(self);
    }
    fn find(self: *Shade, number: versions.Number) ?*versions.Version {
        for (self.versions.items) |version| if (version.number.eql(number)) return version;
        return null;
    }
    pub fn dispatch(self: *Shade, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and (index == 0 or index == 1)) {
            const value = if (index == 0) self.name else self.droplet;
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        }
    }
};

pub const Group = struct {
    base: material.Card,
    shades: std.ArrayList(*Shade) = .empty,
    shade_index: usize = 0,
    pub const inherited_notifications = .{.{ "groupedMaterialModels", "versionChanged()" }};

    pub const Base = material.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("materialChanged()");
        signal.delete();
        // Filtering can change the visible index while the shade is retained.
        // A dedicated notifier keeps the upstream dropdown binding in sync.
        const index_signal = builder.addSignal("groupSelectionIndexChanged()");
        index_signal.delete();
        const models = builder.addProperty("groupedMaterialModels", "QVariantList");
        models.setReadable(true);
        models.setWritable(false);
        models.delete();
        const index = builder.addProperty32("groupSelectionIndex", "int", 1);
        index.setReadable(true);
        index.setWritable(true);
        index.delete();
    }
    pub fn init(object: qt.QObject) !*Group {
        const self = try allocator.create(Group);
        self.* = .{ .base = material.Card.initialize(object) };
        self.base.group = .{ .context = self, .set_version = setVersion, .selected = selected };
        return self;
    }
    pub fn deinit(self: *Group) void {
        self.shades.deinit(allocator);
        self.base.release();
        allocator.destroy(self);
    }
    fn appendShade(self: *Group, shade: *Shade) !void {
        try self.shades.append(allocator, shade);
        for (shade.versions.items) |version| {
            var found = false;
            for (self.base.versions.items) |existing| if (existing.number.eql(version.number)) {
                found = true;
                break;
            };
            if (!found) try self.base.versions.append(allocator, version);
        }
    }
    fn number(self: *Group) versions.Number {
        return self.base.versions.items[@intCast(self.base.index)].number;
    }
    pub fn currentVersions(self: *Group) []const *versions.Version {
        return self.shades.items[self.shade_index].versions.items;
    }
    pub fn containsCode(self: *Group, code: qt.QVariant) bool {
        for (self.shades.items) |shade| {
            for (shade.versions.items) |version| if (versions.sameCode(version.code, code)) return true;
        }
        return false;
    }
    pub fn selectCode(self: *Group, code: qt.QVariant) bool {
        for (self.shades.items, 0..) |shade, shade_index| for (shade.versions.items) |version| {
            if (!versions.sameCode(version.code, code)) continue;
            for (self.base.versions.items, 0..) |candidate, index| if (candidate.number.eql(version.number)) {
                self.commit(shade_index, @intCast(index));
                return true;
            };
        };
        return false;
    }
    fn selected(context: *anyopaque) *versions.Version {
        const self: *Group = @ptrCast(@alignCast(context));
        return self.shades.items[self.shade_index].find(self.number()).?;
    }
    fn commit(self: *Group, shade: usize, version: i32) void {
        const previous_index = self.groupIndex();
        const material_changed = shade != self.shade_index;
        const version_changed = material_changed or version != self.base.index;
        self.shade_index = shade;
        self.base.index = version;
        if (material_changed) {
            var arguments = [_]?*anyopaque{null};
            Object.emit(self.base.base.object, 0, &arguments);
        }
        if (version_changed) self.base.emitVersion();
        // Notify after the version signal has refreshed the filtered list.
        if (self.groupIndex() != previous_index) {
            var arguments = [_]?*anyopaque{null};
            Object.emit(self.base.base.object, 1, &arguments);
        }
    }
    fn setVersion(context: *anyopaque, index: i32) void {
        const self: *Group = @ptrCast(@alignCast(context));
        const target = self.base.versions.items[@intCast(index)].number;
        if (self.shades.items[self.shade_index].find(target) != null) {
            self.commit(self.shade_index, index);
            return;
        }
        for (self.shades.items, 0..) |shade, candidate| if (shade.find(target) != null) {
            self.commit(candidate, index);
            return;
        };
    }
    fn groupIndex(self: *Group) i32 {
        var index: i32 = 0;
        for (self.shades.items, 0..) |shade, candidate| if (shade.find(self.number()) != null) {
            if (candidate == self.shade_index) return index;
            index += 1;
        };
        return 0;
    }
    pub fn dispatch(self: *Group, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and (index == 0 or index == 1)) {
            var arguments = [_]?*anyopaque{null};
            Object.emit(self.base.base.object, index, &arguments);
        } else if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            var values: std.ArrayList(qt.QVariant) = .empty;
            defer values.deinit(allocator);
            defer for (values.items) |value| value.delete();
            for (self.shades.items) |shade| if (shade.find(self.number()) != null) {
                try values.append(allocator, qml.variant(Type.QObjectStar, @ptrCast(&shade.object.ptr)));
            };
            const result = qt.QVariant.new20(values.items);
            defer result.delete();
            qt.QMetaType.destruct(Type.QVariantList, args[0].?);
            _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, result.constData());
        } else if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 1) {
            qml.arg(i32, args, 0).* = self.groupIndex();
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 1) {
            const target = qml.arg(i32, args, 0).*;
            if (target < 0) return;
            var visible: i32 = 0;
            for (self.shades.items, 0..) |shade, candidate| if (shade.find(self.number()) != null) {
                if (visible == target) {
                    self.commit(candidate, self.base.index);
                    return;
                }
                visible += 1;
            };
        }
    }
};
