//! Desktop frame inputs, snapshotted after QML construction and scene changes.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
pub const class_name = "PreForm::PartFrame::PartFrameController";
pub const Object = qml.Object(Controller);
extern fn preform_frame_controller(usize) callconv(.c) ?*anyopaque;
extern fn preform_frame_release(*anyopaque) callconv(.c) void;
extern fn preform_frame_scene(*anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_frame_set_scene(*anyopaque, ?*const anyopaque) callconv(.c) c_int;
extern fn preform_frame_selection(*anyopaque) callconv(.c) c_int;
pub extern fn preform_frame_names(*anyopaque, qt.QVariant) callconv(.c) c_int;
pub extern fn preform_frame_task(*anyopaque, qt.QObject, qt.QObject, *const anyopaque, *const anyopaque, *const anyopaque) callconv(.c) ?*anyopaque;

pub fn register() !void {
    try Object.register("PartFrame", "Controller");
}
pub const Controller = struct {
    pub const qt_class_name = class_name;
    object: qt.QObject,
    handle: *anyopaque,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("sceneChanged()");
        signal.delete();
        const property = builder.addProperty32("scene", "PreForm::Core::QmlScene*", 0);
        property.setReadable(true);
        property.setWritable(true);
        property.setStdCppSet(true);
        property.setEnumOrFlag(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Controller {
        const handle = preform_frame_controller((try native_context.library()).base) orelse return error.NativeFrameControllerConstructionFailed;
        errdefer preform_frame_release(handle);
        const self = try allocator.create(Controller);
        self.* = .{ .object = object, .handle = handle };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        preform_frame_release(self.handle);
        allocator.destroy(self);
    }
    pub fn componentComplete(self: *Controller) !void {
        try self.updateSelection();
        // QML's own scene handlers connect before componentComplete. Retain
        // that ordering instead of capturing selection inside the setter.
        if (!relay.onPropertyChange(self.object, "scene", self.object, self, "PartFrame", updateSelection))
            return error.FrameSelectionConnectionFailed;
    }
    fn updateSelection(self: *Controller) !void {
        if (preform_frame_selection(self.handle) != 1) return error.NativeFrameSelectionFailed;
    }
    fn emit(self: *Controller) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    pub fn dispatch(self: *Controller, call: i32, _: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => if (qml.result(?*anyopaque, args)) |result| {
                const object = qt.QObject{ .ptr = @ptrCast(preform_frame_scene(self.handle) orelse return error.NativeFrameSceneCopyFailed) };
                qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                result.* = @ptrCast(object.ptr);
            },
            qt.qobjectdefs_enums.Call.WriteProperty => switch (preform_frame_set_scene(self.handle, qml.arg(?*anyopaque, args, 0).*)) {
                0 => {},
                1 => self.emit(),
                else => return error.NativeFrameSceneUpdateFailed,
            },
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => self.emit(),
            else => {},
        }
    }
};
