//! Retain the caller's native URL future through the manufacturing upload.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");

extern fn preform_copy_manufacturing_upload_result(usize, qt.QObject, *?*anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_destroy_manufacturing_upload_result(*anyopaque) callconv(.c) void;
extern fn preform_finish_manufacturing_upload_result(usize, *anyopaque, qt.QUrl, *const anyopaque) callconv(.c) c_int;

pub const UploadResult = struct {
    library: native.Library,
    operation: *anyopaque,
    /// Borrowed retained wrapper; the caller's wrapper receives notifications.
    future: qt.QObject,

    pub fn retain(library: native.Library, future: qt.QObject) !UploadResult {
        var copied: ?*anyopaque = null;
        const operation = preform_copy_manufacturing_upload_result(library.base, future, &copied) orelse return error.ExpectedUnfinishedManufacturingUrlResult;
        return .{ .library = library, .operation = operation, .future = .{ .ptr = @ptrCast(copied.?) } };
    }

    pub fn deinit(self: UploadResult) void {
        preform_destroy_manufacturing_upload_result(self.operation);
    }

    pub fn finish(self: UploadResult, url: qt.QUrl, error_text: []const u8) !void {
        const message = qt.QVariant.new24(error_text);
        defer message.delete();
        if (preform_finish_manufacturing_upload_result(self.library.base, self.operation, url, message.constData().?) != 1)
            return error.NativeManufacturingUploadResultCompletionFailed;
    }
};
