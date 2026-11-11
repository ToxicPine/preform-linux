//! Real support-provider values and per-volume UI overrides from the SDK.
const std = @import("std");
const qt = @import("libqt6zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
const class_name = "knobs::SupportSettingsProvider";
extern fn preform_support_from_material(usize, qt.QObject, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_volume_state(usize, qt.QObject, i32, *anyopaque, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_store_volume(usize, qt.QObject, *const anyopaque, ?*const anyopaque) callconv(.c) c_int;
extern fn preform_support_reset_fields(usize, qt.QObject, *const anyopaque, ?*const anyopaque, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_from_model(usize, qt.QObject, *?*anyopaque) callconv(.c) c_int;

pub fn empty() !qt.QObject {
    const library = try native_context.library();
    const spec = registry.objects.support_provider;
    const object = abi.preform_create_native_qobject(library.pointer(*const anyopaque, spec.meta_type), class_name, spec.size) orelse return error.NativeSupportProviderConstructionFailed;
    return .{ .ptr = @ptrCast(object) };
}
fn descriptor() !qt.QMetaType {
    const meta = qt.QMetaType.fromName(class_name);
    errdefer meta.delete();
    if (!meta.isValid() or meta.sizeOf2() != registry.objects.support_provider.size or meta.alignOf() != 8 or !meta.isCopyConstructible() or !meta.isEqualityComparable())
        return error.NativeSupportProviderTypeMismatch;
    return meta;
}
pub fn copy(source: qt.QObject) !qt.QObject {
    if (!source.inherits(class_name)) return error.ExpectedNativeSupportProvider;
    const meta = try descriptor();
    defer meta.delete();
    const storage = try abi.allocateNative(@intCast(meta.sizeOf2()));
    errdefer abi.preform_free_native(storage);
    if (meta.construct22(storage, @ptrCast(source.ptr)) == null) return error.NativeSupportProviderCopyFailed;
    return .{ .ptr = @ptrCast(storage) };
}
pub fn equal(left: qt.QObject, right: qt.QObject) !bool {
    if (!left.inherits(class_name) or !right.inherits(class_name)) return error.ExpectedNativeSupportProvider;
    const meta = try descriptor();
    defer meta.delete();
    return meta.equals(@ptrCast(left.ptr), @ptrCast(right.ptr));
}
pub fn fromMaterial(source: qt.QObject) !qt.QObject {
    var object: ?*anyopaque = null;
    if (preform_support_from_material((try native_context.library()).base, source, &object) != 1) return error.NativeSupportDefaultsFailed;
    return .{ .ptr = @ptrCast(object orelse return error.NativeSupportDefaultsFailed) };
}
pub const Volume = struct {
    id: qt.QVariant,
    settings: ?qt.QObject,
    pub fn deinit(self: Volume) void {
        self.id.delete();
        if (self.settings) |value| value.delete();
    }
};
pub fn volume() !Volume {
    const info = qt.QObject{ .ptr = @ptrCast((try native_context.get()).project_info) };
    const index = info.property("activeBuildVolumeIndex");
    defer index.delete();
    const id = qt.QVariant.new24("");
    errdefer id.delete();
    var settings: ?*anyopaque = null;
    if (preform_support_volume_state((try native_context.library()).base, info, index.toInt(), id.data().?, &settings) < 0)
        return error.NativeSupportVolumeReadFailed;
    return .{ .id = id, .settings = if (settings) |value| qt.QObject{ .ptr = @ptrCast(value) } else null };
}
pub fn store(id: qt.QVariant, settings: ?qt.QObject) !void {
    const configured = try native_context.get();
    if (preform_support_store_volume(configured.library.base, .{ .ptr = @ptrCast(configured.project_info) }, id.constData().?, if (settings) |value| @ptrCast(value.ptr) else null) < 0)
        return error.NativeSupportVolumeWriteFailed;
}
pub fn resetFields(current: qt.QObject, affected: *const anyopaque, baseline: ?qt.QObject) !?qt.QObject {
    var result: ?*anyopaque = null;
    if (preform_support_reset_fields((try native_context.library()).base, current, affected, if (baseline) |value| @ptrCast(value.ptr) else null, &result) < 0)
        return error.NativeSupportFieldResetFailed;
    return if (result) |value| qt.QObject{ .ptr = @ptrCast(value) } else null;
}
pub fn fromModel(supports: qt.QObject) !qt.QObject {
    var result: ?*anyopaque = null;
    if (preform_support_from_model((try native_context.library()).base, supports, &result) != 1) return error.NativeModelSupportSettingsFailed;
    return .{ .ptr = @ptrCast(result orelse return error.NativeModelSupportSettingsFailed) };
}
pub fn child(object: qt.QObject, name: [:0]const u8) !qt.QObject {
    return .{ .ptr = @ptrCast(abi.preform_object_property(@ptrCast(object.ptr), name) orelse return error.NativeSupportKnobGroupUnavailable) };
}
pub fn anyTouchpoints(object: qt.QObject) !bool {
    const neediness = try child(object, "neediness");
    const values = try qml.invoke(neediness, "getKeyValuePairs()", &.{});
    defer values.delete();
    var fields = values.toMap(allocator);
    defer {
        for (fields.keys()) |key| allocator.free(key);
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    inline for (.{ "v03_enabled", "v02_minimaSupportsEnabled", "v02_minimaBlueNoiseSupportsEnabled", "v02_stiffnessCalculatorSupportsEnabled", "v02_needinessSupportsEnabled" }) |name| {
        const value = fields.get(name) orelse return error.NativeSupportGeneratorKnobUnavailable;
        if (value.toBool()) return true;
    }
    return false;
}
pub fn internalSupports(object: qt.QObject) !bool {
    const generation = try child(object, "supportGeneration");
    const values = try qml.invoke(generation, "getKeyValuePairs()", &.{});
    defer values.delete();
    var fields = values.toMap(allocator);
    defer {
        for (fields.keys()) |key| allocator.free(key);
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    return (fields.get("internalSupports_enabled") orelse return error.NativeInternalSupportKnobUnavailable).toBool();
}
pub fn onPlatform(object: qt.QObject) !bool {
    const raft = try child(object, "supportRaft");
    return (try native_context.library()).pointer(*const fn (qt.QObject) callconv(.c) bool, registry.lifecycle.support_on_build_platform)(raft);
}
pub fn pointSize(object: qt.QObject) !f64 {
    return (try native_context.library()).pointer(*const fn (qt.QObject) callconv(.c) f64, registry.lifecycle.effective_touchpoint_diameter)(object);
}
pub fn warningThreshold(object: qt.QObject) !f64 {
    const material = try child(object, "material_Supports");
    const value = material.property("minimumContactDiameterGentleWarning_mm");
    defer value.delete();
    if (value.typeId() != qt.qmetatype_enums.Type.Double) return error.NativeSupportWarningThresholdUnavailable;
    return value.toDouble();
}
