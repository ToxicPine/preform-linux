//! Borrowed SDK services, installed and cleared by their single Services owner.
//! The QML engine dies before this context; estimate requests own their snapshots.
const qt = @import("libqt6zig");
const native = @import("abi.zig");
const Shared = @import("shared.zig").Shared;
const std = @import("std");

pub const Context = struct {
    library: native.Library,
    api: *anyopaque,
    project_info: *anyopaque,
    scene_manager: *anyopaque,
    settings_api: *anyopaque,
    settings_registry: *anyopaque,
    plugin_manager: *anyopaque,
    materials: *const Shared,
};
var current: ?Context = null;

pub fn configure(value: ?Context) void {
    current = value;
}
pub fn get() !Context {
    return current orelse error.NativeServicesUnavailable;
}
pub fn projectInfo() ?*anyopaque {
    return if (current) |value| value.project_info else null;
}
pub fn library() !native.Library {
    return (try get()).library;
}
pub fn pluginManager() !qt.QObject {
    return .{ .ptr = @ptrCast((try get()).plugin_manager) };
}
pub fn materialRegistry() !qt.QObject {
    return .{ .ptr = @ptrCast((try get()).materials.object.?) };
}
pub fn printSettingRegistry() !qt.QObject {
    return .{ .ptr = @ptrCast((try get()).settings_registry) };
}

pub fn featureFlags() !qt.QObject {
    return try singleton("FeatureFlags", "DynamicManager") orelse error.NativeFeatureFlagManagerUnavailable;
}

pub fn consumables() !qt.QObject {
    return try singleton("Consumables", "ConsumableProperties") orelse error.NativeConsumablePropertiesUnavailable;
}

/// A process-lifetime SDK singleton from the pinned registry.
fn singleton(comptime uri: []const u8, comptime name: []const u8) !?qt.QObject {
    const configured = try library();
    inline for (@import("server_registry").singletons) |item| {
        if (comptime std.mem.eql(u8, item.uri, uri) and std.mem.eql(u8, item.name, name))
            return .{ .ptr = @ptrCast(configured.pointer(native.SingletonGetter, item.getter)()) };
    }
    return null;
}
