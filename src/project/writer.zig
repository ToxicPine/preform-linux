//! Private native FORM writers. A started writer always finishes serialization:
//! cancelling its owner only withholds the result, its files are never unlinked
//! beneath the worker, and Services awaits every writer before releasing the
//! API that worker borrows.
const qt = @import("libqt6zig");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;

pub const Returned = *const fn (*anyopaque, ReturnStatus) callconv(.c) void;
extern fn preform_start_writer(qt.QObject, qt.QObject, Returned, *anyopaque) callconv(.c) bool;
extern fn preform_await_writers() callconv(.c) void;

pub const Writer = struct {
    task: ?qt.QObject = null,
    running: bool = false,

    /// Adopts the task handle. `returned(data, status)` runs once on the Qt
    /// thread while `context` lives, and must call `finished` first.
    pub fn start(self: *Writer, task: qt.QObject, context: qt.QObject, returned: Returned, data: *anyopaque) bool {
        self.task = task;
        // A writer may return, and report, before its start call does.
        self.running = true;
        const started = preform_start_writer(task, context, returned, data);
        if (!started) self.running = false;
        return started;
    }

    pub fn finished(self: *Writer) void {
        self.running = false;
    }

    /// The owner keeps its context and files until the writer is not running.
    pub fn deinit(self: *Writer) void {
        if (self.task) |task| task.deleteLater();
        self.* = .{};
    }
};

/// Dispatch Qt events until no started writer is still running.
pub const awaitAll = preform_await_writers;
