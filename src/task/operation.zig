//! Native task ownership for operations dispatched onto the Qt thread.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
pub const Start = *const fn (*anyopaque, *anyopaque) callconv(.c) void;
pub const Dispose = *const fn (*anyopaque) callconv(.c) void;

extern fn preform_make_qt_operation_task(usize, *const anyopaque, *anyopaque, Start, Dispose) callconv(.c) ?*anyopaque;
extern fn preform_hold_qt_operation(*anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_qt_operation_active(*anyopaque) callconv(.c) bool;
extern fn preform_finish_qt_operation(*anyopaque, bool, ?*const anyopaque) callconv(.c) void;
extern fn preform_qt_operation_progress(usize, *anyopaque, f64) callconv(.c) void;

/// Consumes context on every path. Disposal always runs on the Qt thread.
pub fn create(library: native.Library, name: []const u8, context: *anyopaque, start: Start, dispose: Dispose) ?*anyopaque {
    const label = qt.QVariant.new24(name);
    defer label.delete();
    return preform_make_qt_operation_task(library.base, label.constData().?, context, start, dispose);
}

/// Keep the broker alive across notifications that may destroy its native task.
pub const hold = preform_hold_qt_operation;
/// Check native cancellation after a notification, before starting more work.
pub const active = preform_qt_operation_active;
/// Consumes the hold, including after cancellation closed the operation.
pub const finish = preform_finish_qt_operation;
pub const progress = preform_qt_operation_progress;
