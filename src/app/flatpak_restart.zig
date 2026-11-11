//! Restart through Flatpak's portal, in a new sandbox independent of this one.
//!
//! A sandbox ends with its first process, so the desktop cannot start its
//! replacement itself. It exits with the launcher's restart status; the
//! launcher then runs this executable once more, only to ask the portal.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

/// Passed by the launcher ahead of the arguments it was started with.
const launcher_option = "--restart-in-new-sandbox";

/// The exit status of the launcher's restart request, or null when this
/// process was started as the desktop.
pub fn runForLauncher(init: std.process.Init) !?u8 {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    const arguments = launcherArguments(args) orelse return null;
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    spawn(arguments) catch |failure| {
        std.debug.print("{{\"event\":\"flatpak_restart_failed\",\"code\":\"{s}\"}}\n", .{@errorName(failure)});
        return 1;
    };
    return 0;
}

/// The arguments to start again with, when the launcher asks for a restart.
fn launcherArguments(args: []const [:0]u8) ?[]const [:0]u8 {
    var index: usize = 1;
    // The package wrapper names its resources and SDK ahead of every argument.
    while (index + 1 < args.len and (std.mem.eql(u8, args[index], "--resources") or std.mem.eql(u8, args[index], "--vendor-library"))) index += 2;
    if (index >= args.len or !std.mem.eql(u8, args[index], launcher_option)) return null;
    return args[index + 1 ..];
}

fn spawn(arguments: []const [:0]u8) !void {
    const bus = qt.QDBusConnection.sessionBus();
    defer bus.delete();
    if (!bus.isConnected()) return error.FlatpakSessionBusUnavailable;
    const request = qt.QDBusMessage.createMethodCall(
        "org.freedesktop.portal.Flatpak",
        "/org/freedesktop/portal/Flatpak",
        "org.freedesktop.portal.Flatpak",
        "Spawn",
    );
    defer request.delete();
    const argv = qt.QDBusArgument.new();
    defer argv.delete();
    argv.beginArray(Type.QByteArray);
    appendPath(argv, "/app/bin/preform-linux");
    for (arguments) |argument| appendPath(argv, argument);
    argv.endArray();
    const fds = qt.QDBusArgument.new();
    defer fds.delete();
    const descriptor_type = qt.QMetaType.fromName("QDBusUnixFileDescriptor");
    defer descriptor_type.delete();
    if (!descriptor_type.isValid()) return error.FlatpakDescriptorTypeUnavailable;
    fds.beginMap(Type.UInt, descriptor_type.id());
    fds.endMap();
    const environment = qt.QDBusArgument.new();
    defer environment.delete();
    environment.beginMap(Type.QString, Type.QString);
    environment.endMap();
    const argument_type = qt.QMetaType.fromName("QDBusArgument");
    defer argument_type.delete();
    if (!argument_type.isValid()) return error.FlatpakArgumentTypeUnavailable;
    const cwd = qt.QDir.currentPath(allocator);
    defer allocator.free(cwd);
    const terminated_cwd = try allocator.dupeZ(u8, cwd);
    defer allocator.free(terminated_cwd);
    var fields = [_]qt.QVariant{
        qt.QVariant.new15(terminated_cwd[0 .. terminated_cwd.len + 1]),
        qt.QVariant.new44(argument_type, argv.ptr),
        qt.QVariant.new44(argument_type, fds.ptr),
        qt.QVariant.new44(argument_type, environment.ptr),
        // LATEST_VERSION, without WATCH_BUS: the replacement must survive our
        // session-bus disconnect. No host command execution is requested.
        qt.QVariant.new5(2),
        qt.QVariant.new22(allocator, .empty),
    };
    defer for (fields) |field| field.delete();
    request.setArguments(&fields);
    const reply = bus.call3(request, qt.qdbusconnection_enums.CallMode.Block, 30000);
    defer reply.delete();
    if (reply.type0() != qt.qdbusmessage_enums.MessageType.ReplyMessage)
        return error.FlatpakRestartRejected;
    const returned = reply.arguments(allocator);
    defer {
        for (returned) |field| field.delete();
        allocator.free(returned);
    }
    if (returned.len != 1 or returned[0].typeId() != Type.UInt or returned[0].toUInt() == 0)
        return error.FlatpakRestartInvalidReply;
}

/// D-Bus carries a path as bytes that include its terminator.
fn appendPath(argv: qt.QDBusArgument, path: [:0]const u8) void {
    _ = argv.operatorShiftLeft16(path[0 .. path.len + 1]);
}
