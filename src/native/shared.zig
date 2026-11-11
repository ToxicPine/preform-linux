//! The pinned GNU C++ shared_ptr ABI used by upstream's native factories.
const registry = @import("server_registry");
const abi = @import("../qt/abi.zig");
const Library = @import("abi.zig").Library;

pub const Shared = extern struct {
    object: ?*anyopaque = null,
    control: ?*anyopaque = null,

    pub fn clone(self: *const Shared, library: Library) Shared {
        var result = Shared{ .object = self.object };
        library.function(.copy_shared_count)(&result.control, &self.control);
        return result;
    }

    pub fn release(self: *Shared, library: Library) void {
        if (self.control) |control| {
            library.function(.release_shared_count)(control);
        }
        self.* = .{};
    }

    pub fn fromMetaType(library: Library, spec: anytype, name: [:0]const u8) !Shared {
        const object = abi.preform_create_native_qobject(library.pointer(*const anyopaque, spec.meta_type), name.ptr, spec.size) orelse
            return error.NativeQObjectConstructionFailed;
        return fromQObject(object);
    }

    /// Consumes the QObject even if allocating its shared owner fails.
    pub fn fromQObject(object: *anyopaque) !Shared {
        var result: Shared = .{};
        if (!abi.preform_share_qobject(&result, object)) return error.OutOfMemory;
        return result;
    }
};

// The original logger factory returns unique_ptr. Transfer it into the same
// native deleter/control block used by PreForm Server's main function.
pub fn createLogger(library: Library) !Shared {
    const Control = extern struct { vtable: usize, strong: i32, weak: i32, object: *anyopaque };
    const control: *Control = @ptrCast(@alignCast(try abi.allocateNative(@sizeOf(Control))));
    errdefer abi.preform_free_native(control);
    var owned: ?*anyopaque = null;
    library.function(.create_logger)(&owned);
    const object = owned orelse return error.LoggerCreationFailed;
    control.* = .{
        .vtable = library.base + registry.lifecycle.logger_control_vtable + 2 * @sizeOf(usize),
        .strong = 1,
        .weak = 1,
        .object = object,
    };
    return .{ .object = object, .control = control };
}
