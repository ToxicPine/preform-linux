//! QML's crash-reporting switch, backed by the process-wide native Sentry client.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const reporting = @import("crash_reporting");
const registry = @import("server_registry");
extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Reporter);

pub const Reporter = struct {
    pub fn register() !void {
        try Object.register("LibPreForm", "QmlCrashReporter");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const start = builder.addMethod2("enable()", "bool");
        start.delete();
        const stop = builder.addMethod2("disable()", "void");
        stop.delete();
    }

    pub fn init(_: qt.QObject) !*Reporter {
        const self = try allocator.create(Reporter);
        self.* = .{};
        return self;
    }

    pub fn deinit(self: *Reporter) void {
        // Reporting belongs to the process, rather than a transient dialog.
        allocator.destroy(self);
    }

    pub fn dispatch(_: *Reporter, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (index) {
            0 => qml.arg(bool, args, 0).* = enable(),
            1 => reporting.disable(),
            else => unreachable,
        }
    }
};

pub fn restoreConsent() void {
    if (@import("../consent/settings.zig").deviceDataAllowed()) _ = enable();
}

fn enable() bool {
    if (reporting.enabled()) return true;
    return prepare() catch |err| {
        std.debug.print("{{\"event\":\"crash_reporting_error\",\"code\":\"{s}\"}}\n", .{@errorName(err)});
        return false;
    };
}

fn prepare() !bool {
    const dsn = configuredEndpoint() orelse return false;
    const base = qt.QStandardPaths.writableLocation(allocator, qt.qstandardpaths_enums.StandardLocation.AppLocalDataLocation);
    defer allocator.free(base);
    if (base.len == 0) return error.MissingCrashDatabaseDirectory;
    const database = try std.fmt.allocPrintSentinel(allocator, "{s}/Crashes", .{base}, 0);
    defer allocator.free(database);
    const directory = qt.QDir.new2();
    defer directory.delete();
    if (!directory.mkpath(database)) return error.CrashDatabaseDirectoryUnavailable;
    const name = qt.QCoreApplication.applicationName(allocator);
    defer allocator.free(name);
    const version = qt.QCoreApplication.applicationVersion(allocator);
    defer allocator.free(version);
    const release = try std.fmt.allocPrintSentinel(allocator, "{s}@{s}+upstream.{s}", .{ name, version, registry.upstream_version }, 0);
    defer allocator.free(release);
    return reporting.enable(.{
        .dsn = dsn,
        .database = database,
        .release = release,
        .upstream_version = registry.upstream_version,
    });
}

/// This unofficial application has no crash collector of its own. Reports go
/// only to an endpoint the user names, and still need the original
/// device-data consent.
fn configuredEndpoint() ?[:0]const u8 {
    const endpoint = std.mem.span(getenv("PREFORM_CRASH_DSN") orelse return null);
    return if (endpoint.len == 0) null else endpoint;
}
