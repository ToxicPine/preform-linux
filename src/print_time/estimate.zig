//! Own native estimation inputs independently of the desktop and worker lifetime.
const native_context = @import("../native/context.zig");
const std = @import("std");
const abi = @import("../qt/abi.zig");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const registry = @import("server_registry");
const Shared = @import("../native/shared.zig").Shared;

pub const Request = extern struct {
    scene_and_knobs: *const anyopaque,
    material_registry: *const anyopaque,
    estimate_function: *const anyopaque,
    destroy: *const fn (*Request) callconv(.c) void,
};
pub extern fn preform_start_estimate(qt.QObject, *Request, u64, *const fn (qt.QObject, u64, c_int, f64) callconv(.c) void) callconv(.c) c_int;

// The upstream SceneAndKnobs conversion and destructor place the shared knobs
// at 0x218 and its reference count at 0x220, following the copied Core::Scene.
const SceneAndKnobs = extern struct {
    scene: native.Scene,
    knobs: Shared,
};

pub fn create(scene: *anyopaque, knobs: *anyopaque) !*Request {
    const services = try native_context.get();
    const scene_object = qt.QObject{ .ptr = @ptrCast(scene) };
    const knobs_object = qt.QObject{ .ptr = @ptrCast(knobs) };
    if (!scene_object.inherits("PreForm::Core::QmlScene")) return error.InvalidNativeScene;
    if (!knobs_object.inherits("knobs::MaterialProvider")) return error.InvalidNativeKnobs;
    const snapshot = try std.heap.c_allocator.create(Snapshot);
    errdefer std.heap.c_allocator.destroy(snapshot);
    const copied_knobs = try abi.allocateNative(registry.objects.material_provider.size);
    services.library.function(.copy_material_provider)(copied_knobs, knobs);
    snapshot.* = .{
        .request = undefined,
        .inputs = .{ .scene = undefined, .knobs = try Shared.fromQObject(copied_knobs) },
        .materials = services.materials.clone(services.library),
        .library = services.library,
    };
    services.library.function(.copy_core_scene)(&snapshot.inputs.scene, native.coreScene(scene));
    snapshot.request = .{
        .scene_and_knobs = &snapshot.inputs,
        .material_registry = snapshot.materials.object.?,
        .estimate_function = services.library.pointer(*const anyopaque, registry.lifecycle.estimate_print_time),
        .destroy = Snapshot.destroy,
    };
    return &snapshot.request;
}

const Snapshot = struct {
    request: Request,
    inputs: SceneAndKnobs,
    materials: Shared,
    library: native.Library,

    fn destroy(request: *Request) callconv(.c) void {
        const self: *Snapshot = @fieldParentPtr("request", request);
        self.library.function(.destroy_scene_and_knobs)(&self.inputs);
        self.materials.release(self.library);
        std.heap.c_allocator.destroy(self);
    }
};
