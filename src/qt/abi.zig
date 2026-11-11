//! The small private Qt bridge is compiled against the pinned Qt 6.11.1 headers.
//! Public APIs covered by libqt6zig use the binding; unavailable C++ templates
//! and the SDK calling boundary have small dedicated adapters.
const std = @import("std");
const qt = @import("libqt6zig");

extern fn preform_connection_is_valid(qt.QMetaObject__Connection) callconv(.c) bool;

/// The pinned binding omits QMetaObject::Connection's bool conversion.
pub fn connectionIsValid(connection: qt.QMetaObject__Connection) bool {
    return preform_connection_is_valid(connection);
}

extern fn preform_url_list_type() callconv(.c) c_int;

pub fn urlListType() !c_int {
    const id = preform_url_list_type();
    return if (id > 0) id else error.UrlListTypeRegistrationFailed;
}
extern fn preform_url_list(*const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn urlList(input: qt.QVariant) !qt.QVariant {
    if (input.typeId() != qt.qmetatype_enums.Type.QVariantList) return error.ExpectedUrlVariantList;
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_url_list(input.constData().?, @ptrCast(result.ptr)) != 1)
        return error.UrlListConstructionFailed;
    return result;
}
pub extern fn preform_register_meta_type(*const anyopaque) callconv(.c) c_int;
pub extern fn preform_register_enum_type([*:0]const u8, bool) callconv(.c) c_int;
pub extern fn preform_set_enum_owner(c_int, *const anyopaque) callconv(.c) bool;
pub extern fn preform_set_method_argument_type(*anyopaque, [*:0]const u8, c_int, c_int) callconv(.c) bool;
pub extern fn preform_set_method_return_type(*anyopaque, [*:0]const u8, c_int) callconv(.c) bool;
pub extern fn preform_set_method_argument_name(*anyopaque, c_int, c_int, [*:0]const u8) callconv(.c) bool;
pub extern fn preform_register_const_pointer_type(*const anyopaque) callconv(.c) c_int;
extern fn preform_qobject_list(*const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn objectList(input: qt.QVariant) !qt.QVariant {
    if (input.typeId() != qt.qmetatype_enums.Type.QVariantList) return error.ExpectedQObjectVariantList;
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_qobject_list(input.constData().?, @ptrCast(result.ptr)) != 1)
        return error.QObjectListConstructionFailed;
    return result;
}

pub const PoseInterpolator = *const fn (*anyopaque, *const anyopaque, *const anyopaque, f64) callconv(.c) void;
pub extern fn preform_register_camera_animation(camera: *anyopaque, callback: PoseInterpolator) callconv(.c) bool;

extern fn preform_allocate_native(size: usize) callconv(.c) ?*anyopaque;
pub extern fn preform_free_native(memory: *anyopaque) callconv(.c) void;

pub fn allocateNative(size: usize) !*anyopaque {
    return preform_allocate_native(size) orelse error.OutOfMemory;
}
pub extern fn preform_create_native_qobject(*const anyopaque, [*:0]const u8, usize) callconv(.c) ?*anyopaque;
pub extern fn preform_share_qobject(storage: *anyopaque, object: *anyopaque) callconv(.c) bool;
pub extern fn preform_configure_qml_cache(resource_path: [*:0]const u8) callconv(.c) bool;
pub extern fn preform_object_property(object: *anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque;

pub fn objectProperty(object: qt.QObject, name: [:0]const u8) !qt.QObject {
    return .{ .ptr = @ptrCast(preform_object_property(@ptrCast(object.ptr), name) orelse return error.NativeQObjectPropertyUnavailable) };
}
pub extern fn preform_on_property_change(
    sender: *anyopaque,
    name: [*:0]const u8,
    context: *anyopaque,
    callback: *const fn (*anyopaque) callconv(.c) void,
    data: *anyopaque,
) callconv(.c) bool;
pub extern fn preform_on_signal(
    sender: *anyopaque,
    signature: [*:0]const u8,
    context: *anyopaque,
    callback: *const fn (*anyopaque) callconv(.c) void,
    data: *anyopaque,
) callconv(.c) bool;

pub extern fn preform_register_native_type(
    uri: [*:0]const u8,
    name: [*:0]const u8,
    meta_object: *const anyopaque,
    value_type: ?*const anyopaque,
    pointer_type: ?*const anyopaque,
) callconv(.c) c_int;

pub extern fn preform_register_native_singleton(
    uri: [*:0]const u8,
    name: [*:0]const u8,
    instance: *anyopaque,
    pointer_type: ?*const anyopaque,
) callconv(.c) c_int;

const MessageType = enum(c_int) { debug = 0, warning = 1, critical = 2, fatal = 3, info = 4, _ };
const LogCallback = *const fn (MessageType, [*]const u8, usize) callconv(.c) void;
extern fn preform_install_qt_diagnostics(LogCallback) callconv(.c) bool;
pub const QtBaseKind = enum(c_int) { object = 0, list_model = 1, painted_item = 2, sort_filter_model = 3, item_model = 4 };
pub const ConstructionCallback = *const fn (qt.QObject) callconv(.c) void;
pub extern fn preform_register_zig_type([*:0]const u8, [*:0]const u8, *anyopaque, ConstructionCallback, ?ConstructionCallback, bool, QtBaseKind) callconv(.c) c_int;
pub extern fn preform_new_parser_object(ConstructionCallback) callconv(.c) ?*anyopaque;
pub extern fn preform_set_inherited_notify(*anyopaque, [*:0]const u8, [*:0]const u8) callconv(.c) bool;
pub extern fn preform_property_required(qt.QMetaPropertyBuilder) callconv(.c) void;
pub extern fn preform_set_private_signal(*anyopaque, [*:0]const u8) callconv(.c) bool;
pub extern fn preform_webengine_profile_type() callconv(.c) c_int;
pub extern fn preform_spaceball_object(*const fn (qt.QObject, ?*anyopaque, [*:0]const u8) callconv(.c) bool) callconv(.c) ?*anyopaque;

pub fn installDiagnostics() !void {
    if (!preform_install_qt_diagnostics(diagnostics)) return error.QtDiagnosticsInitializationFailed;
}

fn diagnostics(level: MessageType, message: [*]const u8, length: usize) callconv(.c) void {
    const text = message[0..length];
    @import("crash_reporting").breadcrumb(switch (level) {
        .debug => "debug",
        .warning => "warning",
        .critical => "error",
        .fatal => "fatal",
        else => "info",
    }, text);
    switch (level) {
        .debug => std.log.debug("{s}", .{text}),
        .warning => std.log.warn("{s}", .{text}),
        .critical, .fatal => std.log.err("{s}", .{text}),
        else => std.log.info("{s}", .{text}),
    }
}
