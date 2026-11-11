//! Shared contract of the original device-information side-panel models.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Model);
const Field = enum(i32) { visible, component, title };

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "I_DeviceInfoModel");
}

pub fn groupLink(id: qt.QVariant) !qt.QVariant {
    if (id.typeId() != qt.qmetatype_enums.Type.QString) return error.ExpectedDashboardGroupId;
    const text = id.toString(allocator);
    defer allocator.free(text);
    const environment = qt.QProcessEnvironment.systemEnvironment();
    defer environment.delete();
    const dashboard = environment.value2(allocator, "PREFORM_ENV_DASHBOARD_BASE_URL", "https://dashboard.formlabs.com/");
    defer allocator.free(dashboard);
    const url = try std.fmt.allocPrint(allocator, "{s}#printers/group/{s}", .{ dashboard, text });
    defer allocator.free(url);
    return qt.QVariant.new24(url);
}

pub const Model = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::I_DeviceInfoModel";
    pub const pointer_name = qt_class_name ++ "*";
    object: qt.QObject,
    visible: bool = false,
    component: qt.QVariant,
    title: qt.QVariant,

    pub fn initialize(object: qt.QObject) Model {
        const url = qt.QUrl.new();
        defer url.delete();
        return .{ .object = object, .component = qml.variant(qt.qmetatype_enums.Type.QUrl, @ptrCast(url.ptr)), .title = qt.QVariant.new24("") };
    }
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("isVisibleChanged()");
        signal.delete();
        inline for (.{ .{ "visible", "bool", 0 }, .{ "sectionComponentUrl", "QUrl", -1 }, .{ "title", "QString", -1 } }) |field| {
            const property = builder.addProperty32(field[0], field[1], field[2]);
            property.setReadable(true);
            property.setWritable(false);
            property.setEnumOrFlag(std.mem.eql(u8, field[0], "sectionComponentUrl"));
            property.setDesignable(true);
            property.setStored(true);
            property.setConstant(field[2] < 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = initialize(object);
        return self;
    }
    pub fn release(self: *Model) void {
        self.component.delete();
        self.title.delete();
    }
    pub fn deinit(self: *Model) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (std.enums.fromInt(Field, index) orelse return) {
                .visible => qml.arg(bool, args, 0).* = self.visible,
                .component, .title => |field| {
                    const value = if (field == .component) self.component else self.title;
                    qt.QMetaType.destruct(value.typeId(), args[0].?);
                    _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
                },
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index == 0) {
            var signal_args = [_]?*anyopaque{null};
            Object.emit(self.object, 0, &signal_args);
        }
    }
};
