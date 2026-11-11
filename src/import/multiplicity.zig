//! Owning CAD/3MF metadata reads, independent of the model-loading pipeline.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");

extern fn preform_model_sources_need_metadata(usize, *const anyopaque) callconv(.c) bool;
extern fn preform_make_model_multiplicity_task(usize, *const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_multiplicity(*const anyopaque) callconv(.c) bool;
extern fn preform_destroy_model_multiplicity(*anyopaque) callconv(.c) void;

pub fn needed(library: native.Library, sources: qt.QVariant) bool {
    return preform_model_sources_need_metadata(library.base, sources.constData().?);
}

pub const MetadataRead = struct {
    operation: *anyopaque,
    task: qt.QObject,

    /// The caller owns the Qt task. The worker independently retains its
    /// sources/result if cancellation or owner destruction releases this read.
    pub fn init(library: native.Library, sources: qt.QVariant) !MetadataRead {
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        var handle: ?*anyopaque = null;
        const operation = preform_make_model_multiplicity_task(library.base, sources.constData().?, &handle, diagnostic.data().?) orelse return error.ModelMetadataTaskUnavailable;
        return .{ .operation = operation, .task = .{ .ptr = @ptrCast(handle.?) } };
    }

    pub fn multiple(self: MetadataRead) bool {
        return preform_model_multiplicity(self.operation);
    }

    pub fn deinit(self: MetadataRead) void {
        preform_destroy_model_multiplicity(self.operation);
    }
};
