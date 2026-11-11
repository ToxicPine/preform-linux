//! Desktop save dispatch backed by native project snapshots and task handles.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const tasks = @import("tasks.zig");
const native = @import("../native/abi.zig");
const relay = @import("../qt/relay.zig");
const operation_task = @import("../task/operation.zig");
const Writer = @import("writer.zig").Writer;
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const preview = @import("preview.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Call = qt.qobjectdefs_enums.Call;
const Method = enum(i32) { allThumbnailsRendered, dispatch_four, dispatch_three, dispatch_two };
const dependency_names = .{ "projectInfo", "registry", "printSettingsApi", "scheduler", "pluginManager", "projectModifiedTracker" };
const dependency_types = .{ "ProjectInfoProvider*", "PrintSettings::PrintSettingsRegistry*", "PrintSettings::I_PrintSettingsApi*", "CoreRendering::RenderTaskScheduler*", "PreFormPluginManager::PluginManager*", "ProjectModifiedTracker*" };

/// Original MOC uses names relative to PreForm; resolve the same native pointer
/// descriptors before QML caches these properties, after SDK registration.
pub fn registerNativeTypes() !void {
    inline for (dependency_types, 0..) |name, index| {
        const native_type = qt.QMetaType.fromName((if (index == 5) "PreForm::LibPreForm::" else "PreForm::") ++ name);
        defer native_type.delete();
        if (!native_type.isValid()) return error.NativeSaveDependencyTypeUnavailable;
        qt.QMetaType.registerNormalizedTypedef(name, native_type);
    }
}

extern fn preform_capture_save_project(usize, *const anyopaque, ?[*]const i32, usize, ?*const anyopaque, *const preview.ThumbnailSettings, bool, *usize) callconv(.c) ?*anyopaque;
extern fn preform_release_save_project(*anyopaque) callconv(.c) void;
extern fn preform_queue_save_thumbnails(*anyopaque, qt.QObject, qt.QObject, *const fn (*anyopaque, bool) callconv(.c) void, *anyopaque) callconv(.c) bool;
extern fn preform_make_captured_project_save(*anyopaque, *anyopaque, qt.QUrl) callconv(.c) ?*anyopaque;

pub const Controller = struct {
    pub const qt_class_name = "PreForm::LibPreForm::SaveFormFileController";
    object: qt.QObject,
    dependencies: [dependency_names.len]?*anyopaque = @splat(null),

    pub fn register() !void {
        try Object.register("LibPreForm", "SaveFormFileController");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("allThumbnailsRendered()");
        signal.delete();
        inline for (.{
            "dispatchSaveFormFile(QUrl,QVariantList,bool,bool)",
            "dispatchSaveFormFile(QUrl,QVariantList,bool)",
            "dispatchSaveFormFile(QUrl,QVariantList)",
        }, 0..) |signature, index| {
            const method = builder.addMethod2(signature, "PreForm::Task::TaskHandle*");
            const names = [_][]const u8{ "url", "buildVolumeIndices", "renderThumbnails", "userInitiated" };
            method.setParameterNames(allocator, names[0 .. 4 - index]);
            if (index != 0) method.setAttributes(qt.qmetaobject_enums.Attributes.Cloned);
            method.delete();
        }
        inline for (dependency_names, dependency_types) |name, type_name| {
            const property = builder.addProperty(name, type_name);
            property.setReadable(true);
            property.setWritable(true);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(true);
            property.setFinal(true);
            qml.required(property);
            property.delete();
        }
    }

    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        // QMetaMethodBuilder forces signals public; preserve the original MOC
        // access through the existing helper for our owned dynamic metadata.
        if (!abi.preform_set_private_signal(@ptrCast(meta.ptr), "allThumbnailsRendered()"))
            return error.SaveControllerSignalAccessFailed;
    }

    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object };
        return self;
    }

    pub fn deinit(self: *Controller) void {
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            qml.arg(?*anyopaque, args, 0).* = self.dependencies[@intCast(index)];
        } else if (call == Call.WriteProperty) {
            self.dependencies[@intCast(index)] = qml.arg(?*anyopaque, args, 0).*;
        } else if (call == Call.InvokeMetaMethod) {
            const method: Method = @enumFromInt(index);
            if (method == .allThumbnailsRendered) return;
            if (qml.result(?*anyopaque, args)) |result| result.* = null;
            const project = native_context.projectInfo() orelse return error.MissingProjectServices;
            if (self.dependencies[0] != project) return error.UnsupportedProjectInfo;
            const destination = qt.QUrl{ .ptr = @ptrCast(args[1].?) };
            const selected = qml.variant(qt.qmetatype_enums.Type.QVariantList, args[2].?);
            defer selected.delete();
            const render = method == .dispatch_two or qml.arg(bool, args, 3).*;
            const user_initiated = method != .dispatch_four or qml.arg(bool, args, 4).*;
            const name: ?[]const u8 = if (user_initiated) blk: {
                const path = destination.toLocalFile(allocator);
                defer allocator.free(path);
                const info = qt.QFileInfo.new2(path);
                defer info.delete();
                break :blk info.completeBaseName(allocator);
            } else null;
            defer if (name) |text| allocator.free(text);
            const scheduler = if (self.dependencies[3]) |pointer| qt.QObject{ .ptr = @ptrCast(pointer) } else return error.SaveSchedulerUnavailable;
            const operation = try SaveOperation.create(self.object, scheduler, destination, selected, render, name);
            const handle = operation_task.create(operation.library, "Saving FORM file", operation, SaveOperation.start, SaveOperation.dispose) orelse return error.NativeProjectSaveTaskCreationFailed;
            const task = qt.QObject{ .ptr = @ptrCast(handle) };
            qt.QJSEngine.setObjectOwnership(task, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            if (qml.result(?*anyopaque, args)) |result| result.* = handle else task.delete();
        }
    }
};

const SaveOperation = struct {
    library: native.Library,
    api: *anyopaque,
    snapshot: *anyopaque,
    controller: ?qt.QObject,
    scheduler: ?qt.QObject,
    destination: qt.QUrl,
    context: qt.QObject,
    render: bool,
    remaining: usize,
    broker: ?*anyopaque = null,
    writer: Writer = .{},
    closed: bool = false,

    fn create(controller: qt.QObject, scheduler: qt.QObject, destination: qt.QUrl, selected: qt.QVariant, render: bool, name: ?[]const u8) !*SaveOperation {
        if (!destination.isLocalFile()) return error.ProjectDestinationMustBeLocal;
        const configured = try native_context.get();
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const count = info.property("buildVolumeCount");
        defer count.delete();
        var selection = try tasks.selectedVolumes(selected, count.toInt());
        defer selection.deinit(allocator);
        const project = configured.library.function(.project_context)(configured.project_info);
        const project_name = if (name) |text| qt.QVariant.new24(text) else null;
        defer if (project_name) |value| value.delete();
        const settings: preview.ThumbnailSettings = .{ .mode = .visible_models };
        var volumes: usize = 0;
        const snapshot = preform_capture_save_project(configured.library.base, project, selection.items.ptr, selection.items.len, if (project_name) |value| value.constData() else null, &settings, render, &volumes) orelse return error.NativeProjectSaveSnapshotFailed;
        errdefer preform_release_save_project(snapshot);
        const target = qt.QUrl.new2(destination);
        errdefer target.delete();
        const self = try allocator.create(SaveOperation);
        errdefer allocator.destroy(self);
        self.* = .{ .library = configured.library, .api = configured.api, .snapshot = snapshot, .controller = controller, .scheduler = scheduler, .destination = target, .context = qt.QObject.new(), .render = render, .remaining = volumes };
        errdefer self.context.delete();
        if (!relay.onSignal(controller, "destroyed(QObject*)", self.context, self, "save_controller", controllerDestroyed) or
            !relay.onSignal(scheduler, "destroyed(QObject*)", self.context, self, "save_controller", schedulerDestroyed))
            return error.SaveOwnerConnectionFailed;
        const pointer = qt.QVariant.new7(@intFromPtr(self));
        defer pointer.delete();
        _ = self.context.setProperty("_morpfer_save_operation", pointer);
        self.context.onDestroyed(destroyed);
        return self;
    }
    fn controllerDestroyed(self: *SaveOperation) void {
        self.controller = null;
    }
    fn schedulerDestroyed(self: *SaveOperation) void {
        self.scheduler = null;
        if (!self.closed and self.broker != null and self.render and self.remaining != 0)
            self.finish("SaveSchedulerDestroyed");
    }
    fn start(data: *anyopaque, broker: *anyopaque) callconv(.c) void {
        const self: *SaveOperation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.broker = broker;
        self.prepare() catch |failure| self.finish(@errorName(failure));
    }
    fn prepare(self: *SaveOperation) !void {
        operation_task.progress(self.library.base, self.broker.?, 0.05);
        if (!self.active()) return;
        if (!self.render) return self.beginWrite();
        const scheduler = self.scheduler orelse return error.SaveSchedulerDestroyed;
        if (self.remaining == 0) return self.thumbnailsReady();
        if (!preform_queue_save_thumbnails(self.snapshot, scheduler, self.context, rendered, self))
            return error.SaveThumbnailQueueFailed;
    }
    fn rendered(data: *anyopaque, succeeded: bool) callconv(.c) void {
        const self: *SaveOperation = @ptrCast(@alignCast(data));
        if (!self.active()) return;
        if (!succeeded) return self.finish("SaveThumbnailRenderingFailed");
        if (self.remaining == 0) return relay.serviceFailed("save_controller", error.DuplicateSaveThumbnailCompletion);
        self.remaining -= 1;
        if (self.remaining == 0) self.thumbnailsReady() catch |failure| self.finish(@errorName(failure));
    }
    fn thumbnailsReady(self: *SaveOperation) !void {
        if (!self.active()) return;
        if (self.controller) |controller| {
            var arguments = [_]?*anyopaque{null};
            Object.emit(controller, @intFromEnum(Method.allThumbnailsRendered), &arguments);
        }
        if (self.active()) try self.beginWrite();
    }
    fn beginWrite(self: *SaveOperation) !void {
        if (!self.active()) return;
        operation_task.progress(self.library.base, self.broker.?, 0.5);
        if (!self.active()) return;
        const handle = preform_make_captured_project_save(self.snapshot, self.api, self.destination) orelse return error.NativeProjectWriterCreationFailed;
        if (!self.writer.start(.{ .ptr = @ptrCast(handle) }, self.context, written, self))
            return error.SaveWriterStartFailed;
    }
    fn written(data: *anyopaque, status: ReturnStatus) callconv(.c) void {
        const self: *SaveOperation = @ptrCast(@alignCast(data));
        self.writer.finished();
        if (self.closed) return self.release();
        self.finish(if (status == .succeeded) "" else "NativeProjectSaveFailed");
    }
    fn active(self: *SaveOperation) bool {
        return !self.closed and self.broker != null and operation_task.active(self.broker.?);
    }
    fn finish(self: *SaveOperation, message: []const u8) void {
        if (self.closed) return;
        const diagnostic = qt.QVariant.new24(message);
        defer diagnostic.delete();
        const hold = operation_task.hold(self.broker.?) orelse relay.serviceFailed("save_controller", error.SaveTaskHoldFailed);
        operation_task.finish(hold, message.len == 0, diagnostic.constData());
    }
    fn dispose(data: *anyopaque) callconv(.c) void {
        const self: *SaveOperation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.closed = true;
        // A canceled save still finishes its file; `written` then releases.
        if (!self.writer.running) self.release();
    }
    fn release(self: *SaveOperation) void {
        self.writer.deinit();
        self.context.deleteLater();
    }
    fn destroyed(context: qt.QObject) callconv(.c) void {
        const pointer = context.property("_morpfer_save_operation");
        defer pointer.delete();
        const self: *SaveOperation = @ptrFromInt(pointer.toULongLong());
        preform_release_save_project(self.snapshot);
        self.destination.delete();
        allocator.destroy(self);
    }
};
