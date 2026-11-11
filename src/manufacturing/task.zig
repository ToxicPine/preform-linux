//! SDK task ownership around Qt-thread preparation and the upload transport.
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const qml = @import("../qt/object.zig");
const relay = @import("../qt/relay.zig");
const Snapshot = @import("scene.zig").Snapshot;
const UploadResult = @import("upload_result.zig").UploadResult;
const Backend = @import("backend.zig").Backend;
const transport = @import("upload.zig");
const allocator = std.heap.c_allocator;

const operation_task = @import("../task/operation.zig");
const Writer = @import("../project/writer.zig").Writer;
const ReturnStatus = @import("../task/status.zig").ReturnStatus;

/// The application/services must remain alive until aboutToQuit. The native
/// task then closes this operation before the borrowed API can be destroyed.
pub fn create(library: native.Library, api: *anyopaque, scene: qt.QObject, knobs: qt.QObject, future: qt.QObject, token: []const u8) !qt.QObject {
    const application = qt.QCoreApplication.instance();
    if (application.ptr == null or application.thread().ptr != qt.QThread.currentThread().ptr)
        return error.ExpectedManufacturingQtThread;
    const operation = try Operation.create(library, api, scene, knobs, future, token);
    // The C++ bridge consumes operation even when task construction fails.
    const handle = operation_task.create(library, "Submitting quote", operation, Operation.start, Operation.dispose) orelse return error.NativeManufacturingTaskCreationFailed;
    return .{ .ptr = @ptrCast(handle) };
}

const Operation = struct {
    snapshot: Snapshot,
    result: UploadResult,
    backend: Backend,
    api: *anyopaque,
    temporary: qt.QTemporaryDir,
    form_path: []const u8,
    preview_path: []const u8,
    token: []const u8,
    context: qt.QObject,
    broker: ?*anyopaque = null,
    save: Writer = .{},
    upload: ?*transport.Upload = null,
    closed: bool = false,

    fn create(library: native.Library, api: *anyopaque, scene: qt.QObject, knobs: qt.QObject, future: qt.QObject, token: []const u8) !*Operation {
        const snapshot = try Snapshot.capture(library, scene, knobs);
        errdefer snapshot.deinit();
        const result = try UploadResult.retain(library, future);
        errdefer result.deinit();
        const backend = try Backend.init(allocator);
        errdefer backend.deinit();
        const temporary_root = qt.QDir.tempPath(allocator);
        defer allocator.free(temporary_root);
        const template = try std.fmt.allocPrint(allocator, "{s}/morpfer-manufacturing-XXXXXX", .{temporary_root});
        defer allocator.free(template);
        const temporary = qt.QTemporaryDir.new2(template);
        errdefer temporary.delete();
        if (!temporary.isValid()) return error.ManufacturingTemporaryDirectoryFailed;
        const form_path = temporary.filePath(allocator, "manufacturing-quoting-upload.form");
        errdefer allocator.free(form_path);
        const preview_path = temporary.filePath(allocator, "preview.png");
        errdefer allocator.free(preview_path);
        const owned_token = try allocator.dupe(u8, token);
        errdefer allocator.free(owned_token);
        const self = try allocator.create(Operation);
        self.* = .{
            .snapshot = snapshot,
            .result = result,
            .backend = backend,
            .api = api,
            .temporary = temporary,
            .form_path = form_path,
            .preview_path = preview_path,
            .token = owned_token,
            .context = qt.QObject.new(),
        };
        const pointer = qt.QVariant.new7(@intFromPtr(self));
        defer pointer.delete();
        _ = self.context.setProperty("_morpfer_manufacturing_task", pointer);
        self.context.onDestroyed(destroyed);
        return self;
    }

    fn start(data: *anyopaque, broker: *anyopaque) callconv(.c) void {
        const self: *Operation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.broker = broker;
        self.prepare() catch |failure| self.fail(@errorName(failure));
    }

    fn prepare(self: *Operation) !void {
        self.progress(0.05);
        if (self.closed) return;
        const renderer = try @import("../project/preview.zig").Renderer.create();
        defer renderer.deinit();
        const image = try renderer.render(self.snapshot.archive.library, native.coreScene(@ptrCast(self.snapshot.archive.scene.ptr)), .visible_models);
        defer image.delete();
        if (image.isNull() or !image.save22(self.preview_path, "PNG")) return error.ManufacturingPreviewSaveFailed;
        const destination = qt.QUrl.fromLocalFile(self.form_path);
        defer destination.delete();
        const save = try self.snapshot.archive.saveFormTask(self.api, destination, image);
        if (!self.save.start(save, self.context, saved, self))
            return error.ManufacturingSaveStartFailed;
    }

    fn saved(data: *anyopaque, status: ReturnStatus) callconv(.c) void {
        const self: *Operation = @ptrCast(@alignCast(data));
        self.save.finished();
        if (self.closed) return self.release();
        if (status != .succeeded) {
            self.fail("Submitting quote failed.");
            return;
        }
        self.beginUpload() catch |failure| self.fail(@errorName(failure));
    }

    fn beginUpload(self: *Operation) !void {
        const fields = try self.snapshot.uploadFields();
        defer fields.delete();
        self.progress(0.3);
        if (self.closed) return;
        self.upload = try transport.Upload.start(self.backend, .{
            .fields = fields,
            .form_path = self.form_path,
            .preview_path = self.preview_path,
            .token = self.token,
            .completion = uploaded,
            .stage_changed = stageChanged,
            .context = self,
        });
    }

    fn progress(self: *Operation, fraction: f64) void {
        if (!self.closed) if (self.broker) |broker|
            operation_task.progress(self.snapshot.archive.library.base, broker, fraction);
    }

    fn stageChanged(data: *anyopaque, stage: transport.Stage) void {
        const self: *Operation = @ptrCast(@alignCast(data));
        self.progress(switch (stage) {
            .part_file => 0.3,
            .form => 0.6,
            .checkout => 0.9,
        });
    }

    fn uploaded(data: *anyopaque, result: transport.Result) void {
        const self: *Operation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        switch (result) {
            .checkout_url => |address| self.complete(address, ""),
            .failed => |failure| self.fail(if (failure.reason.message.len > 0) failure.reason.message else @errorName(failure.reason.code)),
        }
    }

    fn fail(self: *Operation, message: []const u8) void {
        if (self.closed) return;
        self.complete("", message);
    }

    fn complete(self: *Operation, address: []const u8, message: []const u8) void {
        const url = qt.QUrl.new3(address);
        defer url.delete();
        const diagnostic = qt.QVariant.new24(message);
        defer diagnostic.delete();
        const broker = operation_task.hold(self.broker.?) orelse relay.serviceFailed("manufacturing_task", error.ManufacturingTaskHoldFailed);
        self.result.finish(url, message) catch |failure| relay.serviceFailed("manufacturing_task", failure);
        // Wake the SDK worker last. It may release the task context immediately.
        operation_task.finish(broker, message.len == 0, diagnostic.constData());
    }

    fn dispose(data: *anyopaque) callconv(.c) void {
        const self: *Operation = @ptrCast(@alignCast(data));
        if (self.closed) return;
        self.closed = true;
        if (self.upload) |upload| {
            self.upload = null;
            upload.deinit();
        }
        // The temporary FORM outlives its writer; `saved` then releases.
        if (!self.save.running) self.release();
    }

    fn release(self: *Operation) void {
        self.save.deinit();
        // Defer destruction beyond any active signal callback. The native task
        // never frees Qt/Zig resources from its worker thread.
        self.context.deleteLater();
    }

    fn destroyed(context: qt.QObject) callconv(.c) void {
        const pointer = context.property("_morpfer_manufacturing_task");
        defer pointer.delete();
        const self: *Operation = @ptrFromInt(pointer.toULongLong());
        self.snapshot.deinit();
        self.result.deinit();
        self.backend.deinit();
        self.temporary.delete();
        allocator.free(self.form_path);
        allocator.free(self.preview_path);
        allocator.free(self.token);
        allocator.destroy(self);
    }
};
