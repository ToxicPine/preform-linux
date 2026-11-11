//! Original Dashboard browser profile and native account-cookie synchronization.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Bridge);
const session = @import("session.zig");
const manager_class = session.manager_class;
const Field = enum(i32) { connectionManager, webEngineProfile };
const Signal = enum(i32) { connectionManagerChanged, cookieChanged };
const Method = enum(i32) { syncCookies = std.enums.values(Signal).len, sessionEnded, managerDestroyed };

/// Chromium requires custom schemes before QApplication initializes it.
pub fn initialize() void {
    const scheme = qt.QWebEngineUrlScheme.new2("preform");
    defer scheme.delete();
    scheme.setSyntax(qt.qwebengineurlscheme_enums.Syntax.HostAndPort);
    scheme.setDefaultPort(1061);
    scheme.setFlags(qt.qwebengineurlscheme_enums.Flag.SecureScheme);
    qt.QWebEngineUrlScheme.registerScheme(scheme);
}

pub fn register() !void {
    if (abi.preform_webengine_profile_type() <= 0) return error.WebEngineProfileTypeUnavailable;
    try Object.register("UI.DashboardApp", "DashboardWebEngineProfileBridge");
}

const Bridge = struct {
    pub const qt_class_name = "PreForm::UI::DashboardWebEngineProfileBridge";
    object: qt.QObject,
    profile: qt.QQuickWebEngineProfile,
    manager: ?qt.QObject = null,
    connections: [3]?qt.QMetaObject__Connection = @splat(null),

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addSlot(@tagName(method) ++ "()");
            descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .connectionManager => manager_class ++ "*",
                .webEngineProfile => "QQuickWebEngineProfile*",
            }, if (field == .connectionManager) @intFromEnum(Signal.connectionManagerChanged) else -1);
            descriptor.setReadable(true);
            descriptor.setWritable(field == .connectionManager);
            descriptor.setStdCppSet(field == .connectionManager);
            descriptor.setEnumOrFlag(true);
            descriptor.setConstant(field == .webEngineProfile);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Bridge {
        const self = try allocator.create(Bridge);
        errdefer allocator.destroy(self);
        const profile = qt.QQuickWebEngineProfile.new3("Default", object);
        profile.setHttpUserAgent("PreForm " ++ @import("server_registry").upstream_version);
        profile.setHttpCacheType(qt.qquickwebengineprofile_enums.HttpCacheType.DiskHttpCache);
        profile.setHttpCacheMaximumSize(30_000_000);
        const handler = qt.QWebEngineUrlSchemeHandler.new2(object);
        handler.onRequestStarted(requestStarted);
        profile.installUrlSchemeHandler("preform", handler);
        self.* = .{ .object = object, .profile = profile };
        return self;
    }

    pub fn deinit(self: *Bridge) void {
        self.disconnect();
        // Qt owns the profile and scheme handler as children of the bridge.
        allocator.destroy(self);
    }

    pub fn ready(self: *Bridge) !void {
        const connection = qt.QObject.connect(self.object, "2connectionManagerChanged()", self.object, "1syncCookies()");
        connection.delete();
    }

    fn requestStarted(_: qt.QWebEngineUrlSchemeHandler, _: qt.QWebEngineUrlRequestJob) callconv(.c) void {
        // Upstream deliberately absorbs this scheme. DashboardBrowser handles
        // preform:// links in navigationRequested and rejects the navigation.
    }

    fn emit(self: *Bridge, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }

    fn disconnect(self: *Bridge) void {
        for (&self.connections) |*connection| {
            if (connection.*) |value| {
                _ = qt.QObject.disconnect5(value);
                value.delete();
            }
            connection.* = null;
        }
    }

    fn setManager(self: *Bridge, next: ?qt.QObject) !void {
        if (next) |manager| if (!manager.inherits(manager_class)) return error.ExpectedDashboardManager;
        if ((if (self.manager) |manager| manager.ptr else null) == (if (next) |manager| manager.ptr else null)) return;
        self.disconnect();
        self.manager = next;
        if (next) |manager| {
            self.connections[0] = qt.QObject.connect(manager, "2isLoggedInChanged()", self.object, "1syncCookies()");
            self.connections[1] = qt.QObject.connect(manager, "2sessionEnded()", self.object, "1sessionEnded()");
            self.connections[2] = qt.QObject.connect(manager, "2destroyed(QObject*)", self.object, "1managerDestroyed()");
        }
        self.emit(.connectionManagerChanged);
    }

    fn syncCookies(self: *Bridge) !void {
        const manager = self.manager orelse return;
        const token = try session.accessToken(manager, allocator);
        defer allocator.free(token);
        const locale = qt.QUrl.toPercentEncoding2(allocator, "{\"region\":\"us\",\"language\":\"en\",\"currency\":\"USD\"}", "{}:");
        defer allocator.free(locale);
        const cookies = .{
            .{ "flpc", token },
            .{ "locale", locale },
            .{ "hide-region-bar", "true" },
            .{ "dashboardInPreForm", "true" },
            .{ "dashboardHeaderInPreForm", "true" },
        };
        inline for (cookies) |entry| {
            const cookie = qt.QNetworkCookie.new4(entry[0], entry[1]);
            defer cookie.delete();
            cookie.setDomain("formlabs.com");
            cookie.setPath("/");
            cookie.setSecure(false);
            cookie.setHttpOnly(false);
            self.profile.cookieStore().setCookie(cookie);
        }
        self.emit(.cookieChanged);
    }

    pub fn dispatch(self: *Bridge, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => switch (@as(Field, @enumFromInt(index))) {
                .connectionManager => qml.arg(?*anyopaque, args, 0).* = if (self.manager) |manager| @ptrCast(manager.ptr) else null,
                .webEngineProfile => qml.arg(?*anyopaque, args, 0).* = @ptrCast(self.profile.ptr),
            },
            qt.qobjectdefs_enums.Call.WriteProperty => {
                if (index != @intFromEnum(Field.connectionManager)) return;
                const pointer = qml.arg(?*anyopaque, args, 0).*;
                try self.setManager(if (pointer) |value| .{ .ptr = @ptrCast(value) } else null);
            },
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => switch (index) {
                @intFromEnum(Method.syncCookies) => try self.syncCookies(),
                @intFromEnum(Method.sessionEnded) => {
                    self.profile.cookieStore().deleteAllCookies();
                    try self.syncCookies();
                },
                @intFromEnum(Method.managerDestroyed) => {
                    self.disconnect();
                    self.manager = null;
                },
                else => {},
            },
            else => {},
        }
    }
};
