//! Relaunch requests use the original window close/save/cancel workflow.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const relaunch = @import("relaunch.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(ApplicationCloser);
const Method = enum(i32) { closing, CancelRelaunch, ApplicationClosingHandler, qml_relaunchPreForm };

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "ApplicationCloserObject");
    const object = try Object.create(null);
    errdefer object.delete();
    const application = qt.QCoreApplication.instance();
    const connection = qt.QObject.connect(application, "2aboutToQuit()", object, "1ApplicationClosingHandler()");
    defer connection.delete();
    if (!abi.connectionIsValid(connection)) return error.ApplicationClosingConnectionFailed;
    if (abi.preform_register_native_singleton("LibPreForm", "PreFormApplicationCloser", @ptrCast(object.ptr), null) < 0)
        return error.ApplicationCloserRegistrationFailed;
    return object;
}

const ApplicationCloser = struct {
    pub const qt_class_name = "PreForm::PreFormApplicationCloser";
    object: qt.QObject,
    relaunch: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("closing()");
        signal.delete();
        const cancel = builder.addSlot("CancelRelaunch()");
        cancel.delete();
        const handler = builder.addSlot("ApplicationClosingHandler()");
        handler.setAccess(qt.qmetaobject_enums.Access.Private);
        handler.delete();
        const request = builder.addMethod2("qml_relaunchPreForm()", "void");
        request.delete();
    }
    pub fn init(object: qt.QObject) !*ApplicationCloser {
        const self = try allocator.create(ApplicationCloser);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *ApplicationCloser) void {
        allocator.destroy(self);
    }
    pub fn dispatch(self: *ApplicationCloser, call: i32, index: i32, _: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .closing => {},
            .CancelRelaunch => self.relaunch = false,
            .ApplicationClosingHandler => {
                if (!self.relaunch) return;
                self.relaunch = false;
                relaunch.request();
            },
            .qml_relaunchPreForm => {
                self.relaunch = true;
                var args = [_]?*anyopaque{null};
                Object.emit(self.object, @intFromEnum(Method.closing), &args);
            },
        }
    }
};
