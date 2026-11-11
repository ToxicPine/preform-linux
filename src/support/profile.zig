//! Native FAS clipboard profiles, resolved against the active machine and material.
const qt = @import("libqt6zig");
const std = @import("std");
const native_context = @import("../native/context.zig");
extern fn preform_support_profile_capture(usize, qt.QObject, qt.QObject, qt.QObject, *anyopaque, qt.QObject) callconv(.c) c_int;
extern fn preform_support_profile_restore(usize, qt.QObject, qt.QObject, *const anyopaque, *?*anyopaque, qt.QObject) callconv(.c) c_int;
extern fn preform_support_profile_retarget(usize, qt.QObject, qt.QObject, qt.QObject, *?*anyopaque, qt.QObject) callconv(.c) c_int;
extern fn preform_support_profile_named_capture(usize, qt.QObject, qt.QObject, qt.QObject, *const anyopaque, *const anyopaque, *const anyopaque, *anyopaque, qt.QObject) callconv(.c) c_int;
extern fn preform_support_profile_metadata(usize, *const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn capture(current: qt.QObject, baseline: qt.QObject) !?qt.QVariant {
    const configured = try native_context.get();
    const text = qt.QVariant.new24("");
    errdefer text.delete();
    switch (preform_support_profile_capture(configured.library.base, .{ .ptr = @ptrCast(configured.scene_manager) }, .{ .ptr = @ptrCast(configured.plugin_manager) }, current, text.data().?, baseline)) {
        1 => return text,
        0 => {
            text.delete();
            return null;
        },
        else => return error.NativeSupportProfileCaptureFailed,
    }
}
pub fn restore(text: []const u8, baseline: qt.QObject) !?qt.QObject {
    const configured = try native_context.get();
    const value = qt.QVariant.new24(text);
    defer value.delete();
    var object: ?*anyopaque = null;
    switch (preform_support_profile_restore(configured.library.base, .{ .ptr = @ptrCast(configured.scene_manager) }, .{ .ptr = @ptrCast(configured.plugin_manager) }, value.constData().?, &object, baseline)) {
        1 => return .{ .ptr = @ptrCast(object orelse return error.NativeSupportProfileRestoreFailed) },
        0 => return null,
        else => return error.NativeSupportProfileRestoreFailed,
    }
}
pub fn retarget(source: qt.QObject, baseline: qt.QObject) !?qt.QObject {
    const configured = try native_context.get();
    var object: ?*anyopaque = null;
    switch (preform_support_profile_retarget(configured.library.base, .{ .ptr = @ptrCast(configured.scene_manager) }, .{ .ptr = @ptrCast(configured.plugin_manager) }, source, &object, baseline)) {
        1 => return .{ .ptr = @ptrCast(object orelse return error.NativeSupportProfileRetargetFailed) },
        0 => return null,
        else => return error.NativeSupportProfileRetargetFailed,
    }
}

pub fn captureNamed(source: qt.QObject, id: ?[]const u8, name: []const u8, description: []const u8, baseline: qt.QObject) !?qt.QVariant {
    const configured = try native_context.get();
    const identifier = qt.QVariant.new24(id orelse "");
    defer identifier.delete();
    const label = qt.QVariant.new24(name);
    defer label.delete();
    const details = qt.QVariant.new24(description);
    defer details.delete();
    const text = qt.QVariant.new24("");
    errdefer text.delete();
    switch (preform_support_profile_named_capture(configured.library.base, .{ .ptr = @ptrCast(configured.scene_manager) }, .{ .ptr = @ptrCast(configured.plugin_manager) }, source, identifier.constData().?, label.constData().?, details.constData().?, text.data().?, baseline)) {
        1 => return text,
        0 => {
            text.delete();
            return null;
        },
        else => return error.NativeSupportProfileCaptureFailed,
    }
}
pub fn metadata(text: []const u8) !?qt.QVariant {
    const value = qt.QVariant.new24(text);
    defer value.delete();
    const result = qt.QVariant.new22(std.heap.c_allocator, .empty);
    errdefer result.delete();
    switch (preform_support_profile_metadata((try native_context.library()).base, value.constData().?, result.data().?)) {
        1 => return result,
        0 => {
            result.delete();
            return null;
        },
        else => return error.NativeSupportProfileMetadataFailed,
    }
}
