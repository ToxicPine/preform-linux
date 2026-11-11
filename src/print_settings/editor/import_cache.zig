//! The editor retains one local-path load result, including failures, until cleared.
const std = @import("std");
const qt = @import("libqt6zig");
const native_context = @import("../../native/context.zig");
const allocator = std.heap.c_allocator;
extern fn preform_editor_load_profile(usize, qt.QObject, *const anyopaque, *const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_import_warnings(usize, qt.QObject, qt.QObject, *anyopaque) callconv(.c) c_int;

pub const Entry = struct {
    path: []const u8,
    profile: ?qt.QObject,
    message: qt.QVariant,

    fn deinit(self: Entry) void {
        allocator.free(self.path);
        if (self.profile) |profile| profile.delete();
        self.message.delete();
    }
};

pub const Cache = struct {
    entry: ?Entry = null,

    pub fn clear(self: *Cache) void {
        const previous = self.entry orelse return;
        self.entry = null;
        previous.deinit();
    }

    pub fn get(self: *Cache, api: qt.QObject, url: qt.QUrl) !*const Entry {
        const path = url.toLocalFile(allocator);
        errdefer allocator.free(path);
        if (self.entry) |*entry| if (std.mem.eql(u8, entry.path, path)) {
            allocator.free(path);
            return entry;
        };
        const context = try native_context.get();
        const path_value = qt.QVariant.new24(path);
        defer path_value.delete();
        const message = qt.QVariant.new24("");
        errdefer message.delete();
        var address: ?*anyopaque = null;
        const status = preform_editor_load_profile(context.library.base, api, context.scene_manager, path_value.constData().?, &address, message.data().?);
        errdefer if (address) |pointer| (qt.QObject{ .ptr = @ptrCast(pointer) }).delete();
        if (status != 0 and status != 1) return error.NativeEditorProfileLoadFailed;
        if ((status == 1) != (address != null)) return error.NativeEditorProfileLoadResultMismatch;
        self.clear();
        self.entry = .{ .path = path, .message = message, .profile = if (address) |pointer| .{ .ptr = @ptrCast(pointer) } else null };
        return &self.entry.?;
    }

    pub fn warnings(self: *Cache, api: qt.QObject, url: qt.QUrl) !qt.QVariant {
        const entry = try self.get(api, url);
        const result = qt.QVariant.new25(allocator, &.{});
        errdefer result.delete();
        if (entry.profile) |profile| {
            const context = try native_context.get();
            if (preform_editor_import_warnings(context.library.base, api, profile, result.data().?) != 1)
                return error.NativeEditorImportDiagnosticsUnavailable;
        }
        return result;
    }
};
