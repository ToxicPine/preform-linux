//! Owning SDK scene/knob snapshots for native FORM serialization.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
extern fn preform_capture_archive_scene(usize, qt.QObject, qt.QObject, *?*anyopaque, *?*anyopaque) callconv(.c) c_int;
extern fn preform_make_archive_save_task(usize, *anyopaque, qt.QObject, qt.QObject, qt.QUrl, qt.QImage) callconv(.c) ?*anyopaque;

pub const Snapshot = struct {
    library: native.Library,
    scene: qt.QObject,
    /// Borrowed child of scene, retained alongside the copied geometry.
    knobs: qt.QObject,

    pub fn capture(library: native.Library, scene: qt.QObject, knobs: qt.QObject) !Snapshot {
        var copied_scene: ?*anyopaque = null;
        var copied_knobs: ?*anyopaque = null;
        if (preform_capture_archive_scene(library.base, scene, knobs, &copied_scene, &copied_knobs) != 1)
            return error.NativeArchiveSnapshotFailed;
        return .{ .library = library, .scene = .{ .ptr = @ptrCast(copied_scene.?) }, .knobs = .{ .ptr = @ptrCast(copied_knobs.?) } };
    }

    pub fn deinit(self: Snapshot) void {
        self.scene.delete();
    }

    /// The native task retains its own snapshot, independent of this owner.
    pub fn saveFormTask(self: Snapshot, api: *anyopaque, destination: qt.QUrl, thumbnail: qt.QImage) !qt.QObject {
        const handle = preform_make_archive_save_task(self.library.base, api, self.scene, self.knobs, destination, thumbnail) orelse return error.NativeArchiveSaveTaskCreationFailed;
        return .{ .ptr = @ptrCast(handle) };
    }
};
