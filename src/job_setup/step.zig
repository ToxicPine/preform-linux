//! Shared readonly step contract used by the original job-setup presentation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Step);
const Type = qt.qmetatype_enums.Type;
pub const Section = enum(i32) { none, global_settings, model_settings };
const Signal = enum(i32) {
    isVisibleChanged,
    stepNumberChanged,
    notificationsChanged,
    cardClicked,
    linkActionTriggered,
    descriptionChanged,
    learnMoreLinkChanged,
    summaryChanged,
};
pub const Field = enum { visible, half_width, number, short_title, title, description, link_text, link_tooltip, learn_more, notifications, section, component, action };
const fields = .{
    .{ "visible", "bool", Type.Bool, 0 },
    .{ "canBeHalfWidth", "bool", Type.Bool, -1 },
    .{ "stepNumber", "int", Type.Int, 1 },
    .{ "shortTitle", "QString", Type.QString, -1 },
    .{ "title", "QString", Type.QString, -1 },
    .{ "description", "QString", Type.QString, 5 },
    .{ "linkText", "QString", Type.QString, -1 },
    .{ "linkTooltipText", "QString", Type.QString, -1 },
    .{ "learnMoreLinkUrl", "QString", Type.QString, 6 },
    .{ "notifications", "QVariantList", Type.QVariantList, 2 },
    .{ "section", "int", Type.Int, -1 },
    .{ "sectionComponentUrl", "QUrl", Type.QUrl, -1 },
    .{ "actionButtonComponentUrl", "QUrl", Type.QUrl, -1 },
};

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "BaseJobSetupStep");
}

pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits(Step.qt_class_name)) return error.ExpectedJobSetupStep;
    return Object.from(object);
}

pub const Step = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::BaseJobSetupStep";
    object: qt.QObject,
    values: [fields.len]qt.QVariant,
    summary: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ "()");
            // Upstream keeps this string outside the QML property contract.
            // Sections need an internal notification when selections change.
            if (name == .summaryChanged) signal.setAccess(qt.qmetaobject_enums.Access.Private);
            signal.delete();
        }
        inline for (fields) |field| {
            const property = builder.addProperty32(field[0], field[1], field[3]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(field[3] < 0);
            property.delete();
        }
    }
    pub fn initialize(object: qt.QObject) Step {
        var self: Step = .{ .object = object, .values = undefined, .summary = qt.QVariant.new24("") };
        inline for (fields, 0..) |field, index| {
            const meta = qt.QMetaType.new4(field[2]);
            defer meta.delete();
            self.values[index] = qt.QVariant.new2(meta);
        }
        const visible = qt.QVariant.new8(true);
        self.values[@intFromEnum(Field.visible)].delete();
        self.values[@intFromEnum(Field.visible)] = visible;
        return self;
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = initialize(object);
        return self;
    }
    pub fn release(self: *Step) void {
        for (self.values) |value| value.delete();
        self.summary.delete();
    }
    pub fn deinit(self: *Step) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn emit(self: *Step, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, index, &args);
    }
    pub fn set(self: *Step, field: Field, value: qt.QVariant) !void {
        const index = @intFromEnum(field);
        const copy = qt.QVariant.new3(value);
        defer copy.delete();
        if (!copy.convert2(self.values[index].typeId())) return error.InvalidJobSetupStepField;
        const meta = copy.metaType();
        defer meta.delete();
        if (meta.equals(copy.constData(), self.values[index].constData())) return;
        self.values[index].swap(copy);
        inline for (fields, 0..) |spec, i| if (index == i and spec[3] >= 0) self.emit(spec[3]);
    }
    pub fn text(self: *Step, field: Field, value: []const u8) !void {
        const variant = qt.QVariant.new24(value);
        defer variant.delete();
        try self.set(field, variant);
    }
    pub fn number(self: *Step) i32 {
        return self.values[@intFromEnum(Field.number)].toInt();
    }
    pub fn setSummary(self: *Step, value: qt.QVariant) !void {
        if (value.typeId() != Type.QString) return error.ExpectedJobSetupSummary;
        const meta = value.metaType();
        defer meta.delete();
        if (meta.equals(value.constData(), self.summary.constData())) return;
        const copy = qt.QVariant.new3(value);
        defer copy.delete();
        self.summary.swap(copy);
        self.emit(@intFromEnum(Signal.summaryChanged));
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index >= 0 and index < fields.len) {
            const value = self.values[@intCast(index)];
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index >= 0 and index < std.enums.values(Signal).len) self.emit(index);
    }
};
