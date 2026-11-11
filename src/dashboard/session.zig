//! Account session data shared by the browser profile and manufacturing client.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");

pub const manager_class = "PreForm::WebDashboard::DashboardConnectionManager";

pub fn accessToken(manager: qt.QObject, allocator: std.mem.Allocator) ![]const u8 {
    if (!manager.inherits(manager_class)) return error.ExpectedDashboardConnectionManager;
    // Both pinned Mac and Linux setAccessToken store the owning QString at
    // QObject+0xd8; isLoggedInChanged fires after assigning it. The public
    // persistent-token getter returns a different token from storage.
    const value = qml.variant(qt.qmetatype_enums.Type.QString, @ptrFromInt(@intFromPtr(manager.ptr) + 0xd8));
    defer value.delete();
    return value.toString(allocator);
}
