//! Original consent-gated collection entry point used by print generation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const consent = @import("../consent/settings.zig");
const task = @import("task.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(DataCollectionManager);

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "DataCollectionManager");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "DataCollection", @ptrCast(object.ptr), null) < 0)
        return error.CollectionManagerRegistrationFailed;
    return object;
}

const DataCollectionManager = struct {
    pub const qt_class_name = "PreForm::DataCollection::DataCollectionManager";

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("qml_makeCollectFormFileTaskIfConsent(PreForm::Core::QmlScene*,knobs::MaterialProvider*,QUuid)", "PreForm::Task::TaskHandle*");
        method.setParameterNames(allocator, &.{ "rawScene", "rawKnobs", "jobUuid" });
        method.delete();
    }

    pub fn init(_: qt.QObject) !*DataCollectionManager {
        return allocator.create(DataCollectionManager);
    }

    pub fn deinit(self: *DataCollectionManager) void {
        allocator.destroy(self);
    }

    pub fn dispatch(_: *DataCollectionManager, call: i32, _: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        if (qml.result(?*anyopaque, args)) |result| result.* = null;
        if (!consent.modelDataAllowed()) return;
        const scene = qml.arg(?*anyopaque, args, 1).* orelse return error.CollectionSceneUnavailable;
        const knobs = qml.arg(?*anyopaque, args, 2).* orelse return error.CollectionKnobsUnavailable;
        const uuid = qt.QUuid{ .ptr = @ptrCast(args[3].?) };
        const job_id = uuid.toString1(allocator, qt.quuid_enums.StringFormat.WithoutBraces);
        defer allocator.free(job_id);
        const configured = try native_context.get();
        const created = try task.create(configured.library, configured.api, .{ .ptr = @ptrCast(scene) }, .{ .ptr = @ptrCast(knobs) }, job_id);
        qt.QJSEngine.setObjectOwnership(created, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        if (qml.result(?*anyopaque, args)) |result| result.* = @ptrCast(created.ptr);
    }
};
