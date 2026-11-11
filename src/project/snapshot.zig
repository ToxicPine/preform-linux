//! Owning native snapshots for one volume; no dependency on the active scene.
const qt = @import("libqt6zig");
const native_context = @import("../native/context.zig");
extern fn preform_project_volume_snapshot(usize, qt.QObject, i32, *?*anyopaque, qt.QVariant) callconv(.c) c_int;
extern fn preform_project_scene_items(usize, qt.QObject, qt.QVariant) callconv(.c) c_int;

pub const Snapshot = struct {
    scene: qt.QObject,
    printer: qt.QVariant,
    items: qt.QVariant,

    pub fn read(provider: qt.QObject, index: i32) !Snapshot {
        const base = (try native_context.library()).base;
        var pointer: ?*anyopaque = null;
        const printer = qt.QVariant.new();
        errdefer printer.delete();
        switch (preform_project_volume_snapshot(base, provider, index, &pointer, printer)) {
            1 => {},
            0 => return error.InvalidProjectVolumeIndex,
            else => return error.NativeProjectVolumeSnapshotFailed,
        }
        const scene = qt.QObject{ .ptr = @ptrCast(pointer orelse return error.MissingProjectVolumeScene) };
        errdefer scene.delete();
        const items = qt.QVariant.new();
        errdefer items.delete();
        if (preform_project_scene_items(base, scene, items) != 1) return error.NativeProjectItemsSnapshotFailed;
        return .{ .scene = scene, .printer = printer, .items = items };
    }
    pub fn deinit(self: Snapshot) void {
        self.items.delete();
        self.printer.delete();
        self.scene.delete();
    }
};

pub fn volumeName(provider: qt.QObject, index: i32) !qt.QVariant {
    const library = try native_context.library();
    const project = library.function(.project_context)(@ptrCast(provider.ptr));
    const result = qt.QVariant.new24("");
    const storage = result.data().?;
    qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, storage);
    library.function(.build_volume_display_name)(storage, project, @intCast(index));
    return result;
}
