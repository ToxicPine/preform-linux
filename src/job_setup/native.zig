//! Native value copies and comparisons used by the desktop job-setup owner.
const qt = @import("libqt6zig");
const native_context = @import("../native/context.zig");
const registry = @import("server_registry");
extern fn preform_copy_material_scene(usize, qt.QObject, usize, *?*anyopaque) callconv(.c) c_int;
extern fn preform_material_scene_profile(usize, qt.QObject, qt.QObject, *?*anyopaque) callconv(.c) c_int;
extern fn preform_job_setup_knobs_equal(usize, qt.QObject, qt.QObject, bool, *bool) callconv(.c) c_int;
extern fn preform_upstream_short_version(usize, *anyopaque) callconv(.c) c_int;

/// The controller stores a value copy; later edits to project knobs cannot
/// change the dialog's incoming identity. The caller owns the native QObject.
pub fn copyScene(source: qt.QObject) !qt.QObject {
    var result: ?*anyopaque = null;
    if (preform_copy_material_scene((try native_context.library()).base, source, registry.objects.material_scene.size, &result) != 1)
        return error.NativeMaterialSceneCopyFailed;
    return .{ .ptr = @ptrCast(result orelse return error.NativeMaterialSceneCopyFailed) };
}

/// Registry lookup returns a fresh owning wrapper, or null for an unresolved
/// scene. Do not substitute the active project when a dialog supplies a scene.
pub fn sceneProfile(scene: qt.QObject) !?qt.QObject {
    var result: ?*anyopaque = null;
    if (preform_material_scene_profile((try native_context.library()).base, try native_context.printSettingRegistry(), scene, &result) != 1)
        return error.NativeMaterialSceneProfileFailed;
    return if (result) |pointer| .{ .ptr = @ptrCast(pointer) } else null;
}

pub const Knobs = enum { scene, supports };
pub fn equal(kind: Knobs, left: qt.QObject, right: qt.QObject) !bool {
    var result = false;
    if (preform_job_setup_knobs_equal((try native_context.library()).base, left, right, kind == .supports, &result) != 1)
        return error.NativeJobSetupComparisonFailed;
    return result;
}

pub fn upstreamVersion() !qt.QVariant {
    const result = qt.QVariant.new24("");
    errdefer result.delete();
    if (preform_upstream_short_version((try native_context.library()).base, result.data().?) != 1)
        return error.NativeUpstreamVersionUnavailable;
    return result;
}
