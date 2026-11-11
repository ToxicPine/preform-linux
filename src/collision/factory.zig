//! Original collision singleton backed by cancellable SDK worker tasks.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native = @import("../native/abi.zig");
const native_context = @import("../native/context.zig");
const future = @import("future.zig");
const result = @import("result.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Factory);
const Method = enum(i32) { qml_makeFutureCollisionDetectionResult, qml_makeCollisionDetectionTask };

pub fn register() !void {
    // The server exports this metatype but does not register the desktop
    // factory's return type. Retain its exact native pointer and Qt metadata.
    if (native_context.library()) |library| {
        const descriptor = @import("server_registry").lifecycle.task_handle_pointer_type;
        if (@import("../qt/abi.zig").preform_register_meta_type(library.pointer(*const anyopaque, descriptor)) <= 0) return error.NativeTaskHandleTypeUnavailable;
    } else |_| {}

    try result.register();
    try future.Object.registerUncreatable("CollisionDetection", "FutureCollisionDetectionResult");
    try Object.registerUncreatable("LibPreForm.Native", "CollisionDetectionTaskFactory");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("CollisionDetection", "CollisionDetectionTaskFactory", @ptrCast(object.ptr), null) < 0) return error.CollisionFactoryRegistrationFailed;
    return object;
}
const Factory = struct {
    pub const qt_class_name = "PreForm::CollisionDetection::CollisionDetectionTaskFactory";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ (if (method == .qml_makeFutureCollisionDetectionResult) "()" else "(PreForm::Core::QmlScene*," ++ future.pointer_name ++ ")"), if (method == .qml_makeFutureCollisionDetectionResult) future.pointer_name else "PreForm::Task::TaskHandle*");
            if (method == .qml_makeCollisionDetectionTask) descriptor.setParameterNames(allocator, &.{ "scene", "rawFutureResult" });
            descriptor.delete();
        }
    }
    pub fn init(_: qt.QObject) !*Factory {
        return allocator.create(Factory);
    }
    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Factory, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const object = switch (@as(Method, @enumFromInt(index))) {
            .qml_makeFutureCollisionDetectionResult => try future.create(),
            .qml_makeCollisionDetectionTask => task: {
                const receiver = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 2).* orelse return error.MissingCollisionFuture) };
                if (!receiver.inherits(future.class_name)) return error.ExpectedCollisionFuture;
                const scene = qml.arg(?*anyopaque, args, 1).*;
                if (scene) |pointer| if (!(qt.QObject{ .ptr = @ptrCast(pointer) }).inherits("PreForm::Core::QmlScene")) return error.ExpectedCollisionScene;
                const library = try native_context.library();
                const pointer = future.preform_collision_task(library.base, if (scene) |value| native.coreScene(value) else null, future.Object.from(receiver).state, receiver) orelse return error.CollisionTaskCreationFailed;
                break :task qt.QObject{ .ptr = @ptrCast(pointer) };
            },
        };
        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        qml.arg(?*anyopaque, args, 0).* = @ptrCast(object.ptr);
    }
};
