//! Typed Zig receivers for the C++ connection bridge.
//!
//! The context QObject bounds each connection: Qt disconnects it when the
//! context is destroyed, so the receiver must outlive its context object.
//! A receiver error means a native input contract broke mid-session. It is
//! reported with a stable code and the process exits, matching QML dispatch.
const std = @import("std");
const abi = @import("abi.zig");

pub const Callback = *const fn (*anyopaque) callconv(.c) void;

/// Connect `method(receiver)` to a property's notify signal.
pub fn onPropertyChange(sender: anytype, name: [*:0]const u8, context: anytype, receiver: anytype, comptime service: []const u8, comptime method: anytype) bool {
    return abi.preform_on_property_change(object(sender), name, object(context), slot(Receiver(@TypeOf(receiver)), service, method), @ptrCast(@constCast(receiver)));
}

/// Connect `method(receiver)` by normalized signal signature.
/// The receiver ignores the signal's arguments.
pub fn onSignal(sender: anytype, signature: [*:0]const u8, context: anytype, receiver: anytype, comptime service: []const u8, comptime method: anytype) bool {
    return abi.preform_on_signal(object(sender), signature, object(context), slot(Receiver(@TypeOf(receiver)), service, method), @ptrCast(@constCast(receiver)));
}

/// Adapt `method(receiver)`, returning void or an error union, to a bridge callback.
pub fn slot(comptime T: type, comptime service: []const u8, comptime method: anytype) Callback {
    return struct {
        fn call(data: *anyopaque) callconv(.c) void {
            const receiver: *T = @ptrCast(@alignCast(data));
            switch (@typeInfo(@typeInfo(@TypeOf(method)).@"fn".return_type.?)) {
                .error_union => method(receiver) catch |failure| serviceFailed(service, failure),
                else => method(receiver),
            }
        }
    }.call;
}

pub fn serviceFailed(comptime service: []const u8, failure: anyerror) noreturn {
    std.debug.print("{{\"event\":\"native_service_update_failed\",\"service\":\"" ++ service ++ "\",\"code\":\"{s}\"}}\n", .{@errorName(failure)});
    // QCoreApplication::exit only schedules termination; stale native state
    // must not keep driving the UI.
    std.process.exit(1);
}

fn Receiver(comptime Pointer: type) type {
    return @typeInfo(Pointer).pointer.child;
}

/// Accept raw native QObject pointers or libqt6zig wrappers of any QObject class.
fn object(value: anytype) *anyopaque {
    return if (@typeInfo(@TypeOf(value)) == .pointer) @ptrCast(@constCast(value)) else @ptrCast(value.ptr);
}
