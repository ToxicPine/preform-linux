//! Consent-approved FORM collection using a captured scene and native writer.
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const qml = @import("../qt/object.zig");
const relay = @import("../qt/relay.zig");
const archive = @import("../project/archive.zig");
const Writer = @import("../project/writer.zig").Writer;
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const operation_task = @import("../task/operation.zig");
const transport = @import("upload.zig");
const allocator = std.heap.c_allocator;

pub fn create(library: native.Library, api: *anyopaque, scene: qt.QObject, knobs: qt.QObject, job_id: []const u8) !qt.QObject {
    const app = qt.QCoreApplication.instance();
    if (app.ptr == null or app.thread().ptr != qt.QThread.currentThread().ptr)
        return error.ExpectedCollectionQtThread;
    const operation = try CollectionOperation.create(library, api, scene, knobs, job_id);
    const handle = operation_task.create(library, "Collecting FormFile", operation, CollectionOperation.start, CollectionOperation.dispose) orelse return error.NativeCollectionTaskCreationFailed;
    return .{ .ptr = @ptrCast(handle) };
}

const CollectionOperation = struct {
    snapshot: archive.Snapshot,
    api: *anyopaque,
    temporary: qt.QTemporaryDir,
    form_path: []const u8,
    job_id: []const u8,
    context: qt.QObject,
    broker: ?*anyopaque = null,
    save: Writer = .{},
    upload: ?*transport.Upload = null,
    closed: bool = false,

    fn create(library: native.Library, api: *anyopaque, scene: qt.QObject, knobs: qt.QObject, job_id: []const u8) !*CollectionOperation {
        const snapshot = try archive.Snapshot.capture(library, scene, knobs);
        errdefer snapshot.deinit();
        const root = qt.QDir.tempPath(allocator);
        defer allocator.free(root);
        const template = try std.fmt.allocPrint(allocator, "{s}/morpfer-collection-XXXXXX", .{root});
        defer allocator.free(template);
        const temporary = qt.QTemporaryDir.new2(template);
        errdefer temporary.delete();
        if (!temporary.isValid()) return error.CollectionTemporaryDirectoryFailed;
        const path = temporary.filePath(allocator, "collection.form");
        errdefer allocator.free(path);
        const owned_id = try allocator.dupe(u8, job_id);
        errdefer allocator.free(owned_id);
        const self = try allocator.create(CollectionOperation);
        self.* = .{ .snapshot = snapshot, .api = api, .temporary = temporary, .form_path = path, .job_id = owned_id, .context = qt.QObject.new() };
        const pointer = qt.QVariant.new7(@intFromPtr(self));
        defer pointer.delete();
        _ = self.context.setProperty("_morpfer_collection_task", pointer);
        self.context.onDestroyed(destroyed);
        return self;
    }

    fn start(data: *anyopaque, broker: *anyopaque) callconv(.c) void {
        const self: *CollectionOperation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.broker = broker;
        self.prepare() catch |failure| self.finish(@errorName(failure));
    }

    fn prepare(self: *CollectionOperation) !void {
        operation_task.progress(self.snapshot.library.base, self.broker.?, 0.05);
        if (self.closed) return;
        const destination = qt.QUrl.fromLocalFile(self.form_path);
        defer destination.delete();
        const thumbnail = qt.QImage.new();
        defer thumbnail.delete();
        const save = try self.snapshot.saveFormTask(self.api, destination, thumbnail);
        if (!self.save.start(save, self.context, saved, self))
            return error.CollectionSaveStartFailed;
    }

    fn saved(data: *anyopaque, status: ReturnStatus) callconv(.c) void {
        const self: *CollectionOperation = @ptrCast(@alignCast(data));
        self.save.finished();
        // Cancellation closes this operation before its private writer returns.
        if (self.closed) return self.release();
        // ForwardErrorTask also captures a failed FORM write as optional data.
        if (status != .succeeded) return self.finish("");
        self.beginUpload() catch |failure| self.finish(@errorName(failure));
    }

    fn beginUpload(self: *CollectionOperation) !void {
        const scene_knobs = self.snapshot.scene.property("material_SceneKnobs");
        defer scene_knobs.delete();
        const material = try qml.pointerGadgetProperty(scene_knobs, "identifier_materialCode");
        defer material.delete();
        const material_code = material.toString(allocator);
        defer allocator.free(material_code);
        const machine = try qml.pointerGadgetProperty(scene_knobs, "identifier_machineTypeId");
        defer machine.delete();
        const machine_type_id = machine.toString(allocator);
        defer allocator.free(machine_type_id);
        operation_task.progress(self.snapshot.library.base, self.broker.?, 0.5);
        if (self.closed) return;
        self.upload = try transport.Upload.start(allocator, .{
            .form_path = self.form_path,
            .job_id = self.job_id,
            .material_code = material_code,
            .machine_type_id = machine_type_id,
            .completion = uploaded,
            .context = self,
        });
    }

    fn uploaded(data: *anyopaque, _: transport.Result) void {
        const self: *CollectionOperation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        // The desktop wraps collection in ForwardErrorTask<FormFileUploadResult>:
        // service errors become result data, while TaskHandle reports Succeeded.
        // Its caller uses only that status; optional collection must not fail a print.
        self.finish("");
    }

    fn finish(self: *CollectionOperation, message: []const u8) void {
        if (self.closed) return;
        const diagnostic = qt.QVariant.new24(message);
        defer diagnostic.delete();
        const hold = operation_task.hold(self.broker.?) orelse relay.serviceFailed("collection_task", error.CollectionTaskHoldFailed);
        operation_task.finish(hold, message.len == 0, diagnostic.constData());
    }

    fn dispose(data: *anyopaque) callconv(.c) void {
        const self: *CollectionOperation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.closed = true;
        if (self.upload) |upload| {
            self.upload = null;
            upload.deinit();
        }
        // The temporary FORM outlives its writer; `saved` then releases.
        if (!self.save.running) self.release();
    }

    fn release(self: *CollectionOperation) void {
        self.save.deinit();
        self.context.deleteLater();
    }

    fn destroyed(context: qt.QObject) callconv(.c) void {
        const pointer = context.property("_morpfer_collection_task");
        defer pointer.delete();
        const self: *CollectionOperation = @ptrFromInt(pointer.toULongLong());
        self.snapshot.deinit();
        self.temporary.delete();
        allocator.free(self.form_path);
        allocator.free(self.job_id);
        allocator.destroy(self);
    }
};
