//! SDK-owned asynchronous tasks invoking desktop decisions on their Qt thread.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const Callback = *const fn (qt.QObject, [*:0]const u8, *anyopaque) callconv(.c) bool;
extern fn preform_make_callback_task(usize, *const anyopaque, ?*anyopaque, *const anyopaque, Callback, *anyopaque) callconv(.c) ?*anyopaque;

pub fn create(label: *const anyopaque, receiver: ?*anyopaque, signature: *const anyopaque, diagnostic: qt.QVariant) !?*anyopaque {
    const library = (try native_context.get()).library;
    const result = preform_make_callback_task(library.base, label, receiver, signature, invoke, diagnostic.data().?);
    if (result) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return result;
}

fn invoke(receiver: qt.QObject, signature: [*:0]const u8, diagnostic: *anyopaque) callconv(.c) bool {
    const result = qml.invoke(receiver, std.mem.span(signature), &.{}) catch |err| {
        setMessage(diagnostic, @errorName(err));
        return false;
    };
    defer result.delete();
    if (result.typeId() != qt.qmetatype_enums.Type.QString) {
        setMessage(diagnostic, "Expected a QString task callback result");
        return false;
    }
    qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, diagnostic);
    _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, diagnostic, result.constData());
    const text = result.toString(std.heap.c_allocator);
    defer std.heap.c_allocator.free(text);
    return text.len == 0;
}

fn setMessage(destination: *anyopaque, text: []const u8) void {
    const value = qt.QVariant.new24(text);
    defer value.delete();
    qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, destination);
    _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, destination, value.constData());
}
