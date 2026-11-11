//! A restart starts only after this process has exited: saves have reached
//! their files, settings are stored and the browser profile is closed.
//!
//! A package launcher (AppImage, Flatpak) advertises an exit status and starts
//! the package again once the application exits with it. Without a launcher
//! the application leaves a successor behind: the same executable, which waits
//! for this process to exit and then starts as the application was started.
const std = @import("std");
const linux = std.os.linux;

/// Leads a successor's command line, followed by the process it waits for
/// and the arguments to start with.
const successor_option = "--restart-after-exit-of";

var requested = false;

/// Restart once the application has exited.
pub fn request() void {
    requested = true;
}

/// Carries out a requested restart. Call once everything the application owns
/// has been released. Returns the status to exit with.
pub fn completeAfterExit(init: std.process.Init, exit_status: u8) u8 {
    if (!requested) return exit_status;
    if (launcherStatus(init.environ_map)) |status| return status;
    leaveSuccessor(init) catch |failure| return failed(failure);
    return exit_status;
}

/// Where a successor starts: it waits for the process that left it behind,
/// then becomes the application. Returns at once in any other process.
pub fn awaitPredecessor(init: std.process.Init) ?u8 {
    const arena = init.arena.allocator();
    const arguments = init.minimal.args.toSlice(arena) catch |failure| return failed(failure);
    if (arguments.len < 3 or !std.mem.eql(u8, arguments[1], successor_option)) return null;
    const predecessor = std.fmt.parseInt(linux.pid_t, arguments[2], 10) catch |failure| return failed(failure);
    awaitExit(predecessor) catch |failure| return failed(failure);
    const argv = arena.alloc([]const u8, arguments.len - 2) catch |failure| return failed(failure);
    argv[0] = arguments[0];
    for (arguments[3..], argv[1..]) |argument, *copy| copy.* = argument;
    // Descriptors the predecessor left open end here. Kernels without this
    // request pass them on, as any child process start does.
    _ = linux.close_range(3, std.math.maxInt(linux.fd_t), .{ .UNSHARE = false, .CLOEXEC = true });
    return failed(std.process.replace(init.io, .{ .argv = argv, .environ_map = init.environ_map }));
}

fn launcherStatus(environment: *const std.process.Environ.Map) ?u8 {
    const text = environment.get("MORPFER_RELAUNCH_STATUS") orelse return null;
    const status = std.fmt.parseInt(u8, text, 10) catch return null;
    return if (status == 0) null else status;
}

/// Starts this executable as the successor of this process, with the
/// arguments and environment this process was started with.
fn leaveSuccessor(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const started_with = try init.minimal.args.toSlice(arena);
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, try std.process.executablePathAlloc(init.io, arena));
    try argv.append(arena, successor_option);
    try argv.append(arena, try std.fmt.allocPrint(arena, "{d}", .{linux.getpid()}));
    for (started_with[@min(1, started_with.len)..]) |argument| try argv.append(arena, argument);
    _ = try std.process.spawn(init.io, .{ .argv = argv.items, .environ_map = init.environ_map });
}

/// Returns once the process has terminated, whether or not it was reaped.
fn awaitExit(process: linux.pid_t) !void {
    const opened = linux.pidfd_open(process, 0);
    switch (linux.errno(opened)) {
        .SUCCESS => {},
        .SRCH => return,
        else => return error.PredecessorUnobservable,
    }
    const descriptor: linux.fd_t = @intCast(opened);
    defer _ = linux.close(descriptor);
    var polled = [_]linux.pollfd{.{ .fd = descriptor, .events = linux.POLL.IN, .revents = 0 }};
    while (true) switch (linux.errno(linux.poll(&polled, polled.len, -1))) {
        .SUCCESS => return,
        .INTR => {},
        else => return error.PredecessorUnobservable,
    };
}

fn failed(failure: anyerror) u8 {
    std.debug.print("{{\"event\":\"relaunch_failed\",\"code\":\"{s}\"}}\n", .{@errorName(failure)});
    return 1;
}
