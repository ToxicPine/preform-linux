//! Typed immutable presentation objects required by the upstream job setup grid.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Card);
const Type = qt.qmetatype_enums.Type;

pub const Thickness = union(enum) {
    adaptive,
    mm: f64,
    pub fn eql(self: Thickness, other: Thickness) bool {
        return switch (self) {
            .adaptive => other == .adaptive,
            .mm => |value| other == .mm and value == other.mm,
        };
    }
};
pub const Seamline = enum { minimize, center };
pub const Orientation = enum(i32) { none, flat, vertical, vertical_splint, tilted };
/// Profiles are immutable native snapshots parented to their card or model.
pub const Choice = union(enum) {
    thickness: Thickness,
    seamline: Seamline,
    profile: qt.QObject,
    orientation: Orientation,
    pub fn eql(self: Choice, other: Choice) !bool {
        return switch (self) {
            .thickness => |value| other == .thickness and value.eql(other.thickness),
            .seamline => |value| other == .seamline and value == other.seamline,
            .orientation => |value| other == .orientation and value == other.orientation,
            .profile => |value| blk: {
                if (other != .profile) break :blk false;
                const meta = qt.QMetaType.fromName("PreForm::PrintSettings::QmlPrintSetting*");
                defer meta.delete();
                if (!meta.isValid()) return error.NativePrintSettingTypeUnavailable;
                const input = qt.QVariant.new44(meta, @ptrCast(&other.profile.ptr));
                defer input.delete();
                const equal = try qml.invoke(value, "qml_equalTo(PreForm::PrintSettings::QmlPrintSetting*)", &.{input});
                defer equal.delete();
                break :blk equal.toBool();
            },
        };
    }
};
pub const Field = enum { title, sub_title, sub_title_icon, description, tags, sub_info, icon, badge_icon, learn_more, color, corner_label };
const fields = .{
    .{ "title", "QString", Type.QString },                  .{ "subTitle", "QString", Type.QString },
    .{ "subTitleIconUrl", "QUrl", Type.QUrl },              .{ "description", "QString", Type.QString },
    .{ "cardTags", "QStringList", Type.QStringList },       .{ "subInfo", "QString", Type.QString },
    .{ "iconUrl", "QUrl", Type.QUrl },                      .{ "badgeIconUrl", "QUrl", Type.QUrl },
    .{ "learnMoreUrl", "QUrl", Type.QUrl },                 .{ "color", "QColor", Type.QColor },
    .{ "bottomRightCornerLabel", "QString", Type.QString },
};

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "JobSetupCardModel");
}

pub fn create(parent: qt.QObject, thickness: Thickness) !*Card {
    const self = try createPresentation(parent);
    self.choice = .{ .thickness = thickness };
    return self;
}

pub fn createPresentation(parent: qt.QObject) !*Card {
    return Object.from(try Object.create(parent));
}

/// Takes ownership of a newly allocated native profile wrapper.
pub fn createProfile(parent: qt.QObject, profile: qt.QObject) !*Card {
    const object = try Object.create(parent);
    const self = Object.from(object);
    profile.setParent(object);
    self.choice = .{ .profile = profile };
    return self;
}

pub const Card = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::JobSetupCardModel";
    pub const pointer_name = qt_class_name ++ "*";
    object: qt.QObject,
    values: [fields.len]qt.QVariant,
    choice: ?Choice = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (fields) |field| {
            const property = builder.addProperty(field[0], field[1]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.setEnumOrFlag(field[2] == Type.QUrl or field[2] == Type.QColor);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn initialize(object: qt.QObject) Card {
        var self: Card = .{ .object = object, .values = undefined };
        inline for (fields, 0..) |field, index| {
            const meta = qt.QMetaType.new4(field[2]);
            defer meta.delete();
            self.values[index] = qt.QVariant.new2(meta);
        }
        return self;
    }
    pub fn init(object: qt.QObject) !*Card {
        const self = try allocator.create(Card);
        self.* = initialize(object);
        return self;
    }
    pub fn release(self: *Card) void {
        for (self.values) |value| value.delete();
    }
    pub fn deinit(self: *Card) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn set(self: *Card, field: Field, value: qt.QVariant) !void {
        const index = @intFromEnum(field);
        const copy = qt.QVariant.new3(value);
        errdefer copy.delete();
        if (!copy.convert2(self.values[index].typeId())) return error.InvalidJobSetupCardField;
        self.values[index].delete();
        self.values[index] = copy;
    }
    pub fn text(self: *Card, field: Field, value: []const u8) !void {
        const variant = qt.QVariant.new24(value);
        defer variant.delete();
        try self.set(field, variant);
    }
    pub fn dispatch(self: *Card, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.ReadProperty or index < 0 or index >= self.values.len) return;
        const value = self.values[@intCast(index)];
        qt.QMetaType.destruct(value.typeId(), args[0].?);
        _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
    }
};
