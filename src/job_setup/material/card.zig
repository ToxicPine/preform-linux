//! Original ordinary material-card contract with native version identities.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const cards = @import("../card.zig");
const versions = @import("version.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Card);
const Type = qt.qmetatype_enums.Type;

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "MaterialCardModel");
}

pub fn from(object: qt.QObject) !*Card {
    if (!object.inherits("MaterialCardModel")) return error.ExpectedMaterialCard;
    return Object.from(object);
}

pub fn clone(parent: qt.QObject, source: *Card) !*Card {
    if (source.group != null) return error.ExpectedOrdinaryMaterialCard;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    copyPresentation(self, source);
    for (source.versions.items) |version| try self.versions.append(allocator, try versions.clone(object, version));
    self.index = source.index;
    return self;
}

pub fn copyPresentation(target: *Card, source: *Card) void {
    for (&target.base.values, source.base.values) |*value, input| {
        value.delete();
        value.* = qt.QVariant.new3(input);
    }
    target.custom = source.custom;
    target.open = source.open;
}

/// Presentation and version ordering come from the caller's material policy.
/// This layer neither substitutes print-setting copy nor invents categories.
pub fn create(parent: qt.QObject, input: qt.QVariant, presentation: qt.QVariant, selected: qt.QVariant) !*Card {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try present(self, presentation);
    try appendVersions(object, &self.versions, input);
    const selected_code = selected.toString(allocator);
    defer allocator.free(selected_code);
    if (selected_code.len > 0) {
        var found = false;
        for (self.versions.items, 0..) |version, index| {
            const code = version.code.toString(allocator);
            defer allocator.free(code);
            if (std.mem.eql(u8, code, selected_code)) {
                self.index = @intCast(index);
                found = true;
                break;
            }
        }
        if (!found) return error.UnknownMaterialCardVersion;
    }
    const first = self.versions.items[0].code.toString(allocator);
    defer allocator.free(first);
    self.open = std.mem.eql(u8, first, "FLOPEN01");
    return self;
}

pub fn present(self: *Card, presentation: qt.QVariant) !void {
    var fields = presentation.toMap(allocator);
    defer {
        for (fields.keys()) |key| allocator.free(key);
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    if (fields.count() != 5) return error.InvalidMaterialCardPresentation;
    const custom = fields.get("isCustom") orelse return error.InvalidMaterialCardPresentation;
    if (custom.typeId() != Type.Bool) return error.InvalidMaterialCardPresentation;
    inline for (.{ "title", "description", "iconUrl", "learnMoreUrl" }) |key| {
        const value = fields.get(key) orelse return error.InvalidMaterialCardPresentation;
        if (value.typeId() != Type.QString and !(std.mem.endsWith(u8, key, "Url") and value.typeId() == Type.QUrl))
            return error.InvalidMaterialCardPresentation;
    }
    self.custom = custom.toBool();
    inline for (.{ .{ "title", cards.Field.title }, .{ "description", cards.Field.description }, .{ "iconUrl", cards.Field.icon }, .{ "learnMoreUrl", cards.Field.learn_more } }) |field|
        try self.base.set(field[1], fields.get(field[0]).?);
}

pub fn appendVersions(parent: qt.QObject, output: *std.ArrayList(*versions.Version), input: qt.QVariant) !void {
    const profiles = input.toList(allocator);
    defer allocator.free(profiles);
    defer for (profiles) |profile| profile.delete();
    if (profiles.len == 0) return error.ExpectedMaterialVersions;
    var family_name: ?qt.QVariant = null;
    defer if (family_name) |name| name.delete();
    for (profiles) |profile| {
        const pointer_value = qt.QVariant.new3(profile);
        defer pointer_value.delete();
        if (!pointer_value.convert2(Type.QObjectStar)) return error.ExpectedNativePrintSetting;
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(pointer_value.constData().?))).*;
        const version = try versions.create(parent, pointer);
        const code = version.code.toString(allocator);
        defer allocator.free(code);
        if (code.len < 6) return error.ExpectedNativeMaterialCode;
        const source = qt.QObject{ .ptr = @ptrCast(pointer.?) };
        const name = source.property("materialName");
        defer name.delete();
        if (family_name) |first| {
            if (!versions.sameCode(first, name)) return error.MixedMaterialCardFamilies;
        } else family_name = qt.QVariant.new3(name);
        var duplicate = false;
        for (output.items) |item| {
            const previous = item.code.toString(allocator);
            defer allocator.free(previous);
            if (std.mem.eql(u8, previous, code)) {
                duplicate = true;
                break;
            }
        }
        if (duplicate) version.object.delete() else try output.append(allocator, version);
    }
}

pub const Card = struct {
    base: cards.Card,
    versions: std.ArrayList(*versions.Version) = .empty,
    index: i32 = 0,
    custom: bool = false,
    open: bool = false,
    group: ?struct {
        context: *anyopaque,
        set_version: *const fn (*anyopaque, i32) void,
        selected: *const fn (*anyopaque) *versions.Version,
    } = null,

    pub const Base = cards.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("versionChanged()");
        signal.delete();
        inline for (.{ .{ "versionModels", "QVariantList", -1, false }, .{ "versionSelectionIndex", "int", 0, true }, .{ "isGroupCard", "bool", -1, false }, .{ "isCustom", "bool", -1, false }, .{ "isOpenMaterialCard", "bool", -1, false } }) |field| {
            const property = builder.addProperty32(field[0], field[1], field[2]);
            property.setReadable(true);
            property.setWritable(field[3]);
            property.setConstant(field[2] < 0);
            property.delete();
        }
    }
    pub fn initialize(object: qt.QObject) Card {
        return .{ .base = cards.Card.initialize(object) };
    }
    pub fn init(object: qt.QObject) !*Card {
        const self = try allocator.create(Card);
        self.* = initialize(object);
        return self;
    }
    pub fn release(self: *Card) void {
        self.versions.deinit(allocator);
        self.base.release();
    }
    pub fn deinit(self: *Card) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn selected(self: *Card) *versions.Version {
        if (self.group) |group| return group.selected(group.context);
        return self.versions.items[@intCast(self.index)];
    }
    pub fn emitVersion(self: *Card) void {
        var arguments = [_]?*anyopaque{null};
        Object.emit(self.base.object, 0, &arguments);
    }
    pub fn setIndex(self: *Card, next: i32) void {
        if (next < 0 or @as(usize, @intCast(next)) >= self.versions.items.len or next == self.index) return;
        if (self.group) |group| {
            group.set_version(group.context, next);
            return;
        }
        self.index = next;
        self.emitVersion();
    }
    pub fn dispatch(self: *Card, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index == 0) {
            self.emitVersion();
        } else if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (index) {
            0 => {
                const values = try allocator.alloc(qt.QVariant, self.versions.items.len);
                defer allocator.free(values);
                for (self.versions.items, values) |version, *value|
                    value.* = qml.variant(Type.QObjectStar, @ptrCast(&version.object.ptr));
                defer for (values) |value| value.delete();
                const result = qt.QVariant.new20(values);
                defer result.delete();
                qt.QMetaType.destruct(Type.QVariantList, args[0].?);
                _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, result.constData());
            },
            1 => qml.arg(i32, args, 0).* = self.index,
            2 => qml.arg(bool, args, 0).* = self.group != null,
            3 => qml.arg(bool, args, 0).* = self.custom,
            4 => qml.arg(bool, args, 0).* = self.open,
            else => {},
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 1) {
            const next = qml.arg(i32, args, 0).*;
            // The original can throw for an invalid index. Keep Qt property
            // writes within bounds without changing selection or emitting.
            self.setIndex(next);
        }
    }
};
