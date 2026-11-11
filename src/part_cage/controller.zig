//! Keep the original SDK controller attached to the active project inputs.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const abi = @import("../qt/abi.zig");

extern fn preform_cage_set_scene(usize, *anyopaque, *const anyopaque) callconv(.c) c_int;
extern fn preform_cage_set_knobs(usize, *anyopaque, *anyopaque) callconv(.c) c_int;

pub fn updateScene(library: native.Library, controller: *anyopaque, project: *anyopaque) !void {
    const scene = abi.preform_object_property(project, "scene") orelse return error.MissingActiveScene;
    if (!(qt.QObject{ .ptr = @ptrCast(scene) }).inherits("PreForm::Core::QmlScene"))
        return error.ExpectedNativeScene;
    if (preform_cage_set_scene(library.base, controller, native.coreScene(scene)) != 1)
        return error.NativeCageSceneUpdateFailed;
}

pub fn updateKnobs(library: native.Library, controller: *anyopaque, project: *anyopaque) !void {
    const knobs = abi.preform_object_property(project, "activeKnobs") orelse return error.MissingActiveKnobs;
    const layout = abi.preform_object_property(knobs, "autoLayout") orelse return error.MissingLayoutKnobs;
    if (preform_cage_set_knobs(library.base, controller, layout) != 1)
        return error.NativeCageKnobsUpdateFailed;
}
