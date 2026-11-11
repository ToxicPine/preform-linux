//! Original frame factory over the SDK's cancellable frame geometry operation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const registry = @import("server_registry");
const controller = @import("controller.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Factory);
const class_name = "PreForm::PartFrame::PartFrameTaskFactory";

pub fn createSingleton() !qt.QObject {
    const library = try native_context.library();
    inline for (.{ registry.objects.scene_future, registry.objects.string_future }) |spec| {
        inline for (.{ spec.meta_type, spec.pointer_meta_type }) |descriptor| {
            if (descriptor == 0 or abi.preform_register_meta_type(library.pointer(*const anyopaque, descriptor)) <= 0)
                return error.NativeFrameFutureTypeUnavailable;
        }
    }
    if (abi.preform_register_meta_type(library.pointer(*const anyopaque, registry.lifecycle.task_handle_pointer_type)) <= 0)
        return error.NativeTaskHandleTypeUnavailable;
    try controller.register();
    try Object.registerUncreatable("LibPreForm.Native", "PartFrameTaskFactory");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("PartFrame", "TaskFactory", @ptrCast(object.ptr), null) < 0)
        return error.FrameFactoryRegistrationFailed;
    return object;
}

fn nextName(handle: *anyopaque) !qt.QVariant {
    const value = qt.QVariant.new();
    defer value.delete();
    if (controller.preform_frame_names(handle, value) != 1) return error.NativeFrameNamesUnavailable;
    if (value.typeId() != qt.qmetatype_enums.Type.QStringList) return error.NativeFrameNamesTypeMismatch;
    const names = value.toStringList(allocator);
    defer {
        for (names) |name| allocator.free(name);
        allocator.free(names);
    }
    // The original uses QObject's translation context, then chooses the first
    // positive suffix absent from all model names (including numeric gaps).
    const prefix = qt.QObject.tr(allocator, "Frame");
    defer allocator.free(prefix);
    var used: std.AutoHashMap(i32, void) = .init(allocator);
    defer used.deinit();
    for (names) |name| {
        if (!std.mem.startsWith(u8, name, prefix)) continue;
        const suffix = qt.QVariant.new24(name[prefix.len..]);
        defer suffix.delete();
        var valid = false;
        const index = suffix.toInt1(&valid);
        if (valid) try used.put(index, {});
    }
    var index: i32 = 1;
    while (used.contains(index)) index = std.math.add(i32, index, 1) catch return error.FrameNameIndexExhausted;
    const name = try std.fmt.allocPrint(allocator, "{s} {d}", .{ prefix, index });
    defer allocator.free(name);
    return qt.QVariant.new24(name);
}
fn translated(comptime text: [:0]const u8) qt.QVariant {
    const text_value = qt.QCoreApplication.translate(allocator, class_name, text);
    defer allocator.free(text_value);
    return qt.QVariant.new24(text_value);
}
const Factory = struct {
    pub const qt_class_name = class_name;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("qml_makeCreateFrameTask(PreForm::Core::U_QmlScene*,U_QString*," ++ controller.class_name ++ "*)", "PreForm::Task::TaskHandle*");
        method.setParameterNames(allocator, &.{ "rawFutureScene", "rawFutureErrorString", "controller" });
        method.delete();
    }
    pub fn init(_: qt.QObject) !*Factory {
        return allocator.create(Factory);
    }
    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Factory, call: i32, _: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const input = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 3).* orelse return error.MissingFrameController) };
        if (!input.inherits(controller.class_name)) return error.ExpectedFrameController;
        const source = controller.Object.from(input);
        const scene = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).* orelse return error.MissingFrameSceneFuture) };
        const failure = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 2).* orelse return error.MissingFrameErrorFuture) };
        const name = try nextName(source.handle);
        defer name.delete();
        const unsupported = translated("All selected models must be supported and fully rafted before creating a frame.");
        defer unsupported.delete();
        const unexpected = translated("Unexpected error happened during framing");
        defer unexpected.delete();
        const object = qt.QObject{ .ptr = @ptrCast(controller.preform_frame_task(source.handle, scene, failure, name.constData().?, unsupported.constData().?, unexpected.constData().?) orelse return error.NativeFrameTaskConstructionFailed) };
        if (qml.result(?*anyopaque, args)) |result| {
            qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            result.* = @ptrCast(object.ptr);
        } else object.delete();
    }
};
