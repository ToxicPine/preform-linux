//! The desktop's Windows-only taskbar hook has no effect on Linux or macOS.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(TaskbarConfiguration);

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "TaskBarConfigurationObject");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "TaskBarConfiguration", @ptrCast(object.ptr), null) < 0)
        return error.TaskbarConfigurationRegistrationFailed;
    return object;
}

const TaskbarConfiguration = struct {
    pub const qt_class_name = "PreForm::TaskBarConfiguration";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("configureWindowsTaskbar(QObject*)", "void");
        method.setParameterNames(allocator, &.{"windowObject"});
        method.delete();
    }
    pub fn init(_: qt.QObject) !*TaskbarConfiguration {
        return allocator.create(TaskbarConfiguration);
    }
    pub fn deinit(self: *TaskbarConfiguration) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *TaskbarConfiguration, _: i32, _: i32, _: qml.Args) !void {}
};
