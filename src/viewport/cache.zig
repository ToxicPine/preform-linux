//! Owning scene/settings snapshots and the SDK's viewport analysis boundary.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
extern fn preform_viewport_caches(usize, *qt.QObject, *qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_copy_scene(usize, qt.QObject) callconv(.c) ?*anyopaque;
extern fn preform_viewport_uses_neediness(usize, qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_model_ids(usize, qt.QObject, qt.QVariant) callconv(.c) c_int;
extern fn preform_viewport_voxelize(usize, qt.QObject, qt.QVariant, qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_minima(usize, qt.QObject, qt.QVariant, qt.QObject, qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_neediness(usize, qt.QObject, qt.QVariant, bool) callconv(.c) c_int;
extern fn preform_viewport_manual_neediness(usize, qt.QObject, qt.QVariant, qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_manual_edited(usize, qt.QObject, qt.QVariant) callconv(.c) c_int;
extern fn preform_viewport_evict(usize, qt.QVariant, bool) callconv(.c) c_int;
extern fn preform_viewport_reset_analysis(usize, qt.QVariant, bool) callconv(.c) c_int;
extern fn preform_viewport_stop(usize, qt.QVariant) callconv(.c) c_int;
extern fn preform_viewport_refresh(usize, qt.QObject) callconv(.c) c_int;
extern fn preform_viewport_support_diagnostics(usize, qt.QObject, qt.QVariant) callconv(.c) c_int;

/// SDK caches are borrowed singletons; only snapshots belong to the desktop.
pub const Caches = struct {
    library: native.Library,
    minima: qt.QObject,
    neediness: qt.QObject,

    pub fn open(library: native.Library) !Caches {
        var result: Caches = .{ .library = library, .minima = .{ .ptr = null }, .neediness = .{ .ptr = null } };
        if (preform_viewport_caches(library.base, &result.minima, &result.neediness) != 1)
            return error.NativeViewportCachesUnavailable;
        return result;
    }
    pub fn copyScene(self: Caches, source: qt.QObject) !qt.QObject {
        return .{ .ptr = @ptrCast(preform_viewport_copy_scene(self.library.base, source) orelse return error.NativeViewportSceneCopyFailed) };
    }
    pub fn usesNeediness(self: Caches, scene: qt.QObject) !bool {
        return accepted(preform_viewport_uses_neediness(self.library.base, scene));
    }
    pub fn modelIds(self: Caches, scene: qt.QObject) !qt.QVariant {
        const result = qt.QVariant.new();
        errdefer result.delete();
        if (preform_viewport_model_ids(self.library.base, scene, result) != 1)
            return error.NativeViewportModelIdsFailed;
        return result;
    }
    pub fn voxelize(self: Caches, scene: qt.QObject, identifier: qt.QVariant, knobs: qt.QObject) !void {
        _ = try accepted(preform_viewport_voxelize(self.library.base, scene, identifier, knobs));
    }
    pub fn requestMinima(self: Caches, scene: qt.QObject, identifier: qt.QVariant, knobs: qt.QObject, manager: qt.QObject) !void {
        _ = try accepted(preform_viewport_minima(self.library.base, scene, identifier, knobs, manager));
    }
    pub fn requestNeediness(self: Caches, scene: qt.QObject, identifier: qt.QVariant, shade_platform: bool) !void {
        _ = try accepted(preform_viewport_neediness(self.library.base, scene, identifier, shade_platform));
    }
    pub fn requestManualNeediness(self: Caches, scene: qt.QObject, identifier: qt.QVariant, manager: qt.QObject) !void {
        _ = try accepted(preform_viewport_manual_neediness(self.library.base, scene, identifier, manager));
    }
    pub fn hasManualEdits(self: Caches, manager: qt.QObject, identifier: qt.QVariant) !bool {
        return accepted(preform_viewport_manual_edited(self.library.base, manager, identifier));
    }
    pub fn evict(self: Caches, identifier: qt.QVariant, geometry: bool) !void {
        _ = try accepted(preform_viewport_evict(self.library.base, identifier, geometry));
    }
    pub fn resetAnalysis(self: Caches, identifier: qt.QVariant, manual: bool) !void {
        _ = try accepted(preform_viewport_reset_analysis(self.library.base, identifier, manual));
    }
    pub fn stopNeediness(self: Caches, identifiers: qt.QVariant) !void {
        _ = try accepted(preform_viewport_stop(self.library.base, identifiers));
    }
    pub fn refreshScene(self: Caches, scene: qt.QObject) !void {
        _ = try accepted(preform_viewport_refresh(self.library.base, scene));
    }
    pub fn copySupportDiagnostics(self: Caches, scene: qt.QObject, identifier: qt.QVariant) !void {
        _ = try accepted(preform_viewport_support_diagnostics(self.library.base, scene, identifier));
    }
};

fn accepted(status: c_int) !bool {
    return switch (status) {
        0 => false,
        1 => true,
        else => error.NativeViewportAnalysisFailed,
    };
}

/// MaterialProvider's Qt copy constructor retains all native knob groups.
/// Tasks copy the inputs they need before this snapshot can be replaced.
pub const SettingsSnapshot = struct {
    meta_type: qt.QMetaType,
    object: qt.QObject,

    pub fn copy(source: qt.QObject) !SettingsSnapshot {
        if (!source.inherits("knobs::MaterialProvider")) return error.ExpectedMaterialProvider;
        const meta_type = qt.QMetaType.fromName("knobs::MaterialProvider");
        errdefer meta_type.delete();
        if (!meta_type.isCopyConstructible() or meta_type.sizeOf2() != 744 or meta_type.alignOf() != 8)
            return error.NativeMaterialProviderLayoutMismatch;
        const pointer = meta_type.create1(@ptrCast(source.ptr)) orelse return error.NativeMaterialProviderCopyFailed;
        return .{ .meta_type = meta_type, .object = .{ .ptr = @ptrCast(pointer) } };
    }
    pub fn deinit(self: SettingsSnapshot) void {
        self.meta_type.destroy2(@ptrCast(self.object.ptr));
        self.meta_type.delete();
    }
};
