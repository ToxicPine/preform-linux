//! Narrow ownership boundary for the SDK's loopback HTTP listener and handler.
const qt = @import("libqt6zig");
const Shared = @import("../native/shared.zig").Shared;
const Library = @import("../native/abi.zig").Library;
extern fn preform_http_transport_open(usize, *const Shared, *const Shared, u16, *qt.QObject) callconv(.c) ?*anyopaque;
extern fn preform_http_transport_close(*anyopaque) callconv(.c) void;

pub const Listener = struct {
    owner: *anyopaque,
    tcp: qt.QTcpServer,

    pub fn open(library: Library, api: *const Shared, projects: *const Shared, port: u16) !Listener {
        var object: qt.QObject = .{ .ptr = null };
        const owner = preform_http_transport_open(library.base, api, projects, port, &object) orelse
            return error.HttpTransportCreationFailed;
        return .{ .owner = owner, .tcp = .{ .ptr = @ptrCast(object.ptr) } };
    }

    pub fn close(self: Listener) void {
        preform_http_transport_close(self.owner);
    }
};
