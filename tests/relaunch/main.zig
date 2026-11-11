//! Completes a restart the way the application's main does, and reports each
//! process that reaches the application's start.
const std = @import("std");
const linux = std.os.linux;
const relaunch = @import("relaunch");

const Report = struct {
    pid: linux.pid_t,
    arguments: []const [:0]const u8,
    kept_variable: ?[]const u8,
    inherited_descriptor_open: bool,
    predecessor_exited: bool,
};

pub fn main(init: std.process.Init) !u8 {
    if (relaunch.awaitPredecessor(init)) |exit_status| return exit_status;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 4) return error.InvalidTestArguments;
    const mode = arguments[2];
    const inherited_descriptor = try std.fmt.parseInt(linux.fd_t, arguments[3], 10);
    const cwd = std.Io.Dir.cwd();
    const started_marker = arguments[1];
    const exited_marker = try std.fmt.allocPrint(arena, "{s}.exited", .{started_marker});
    const report: Report = .{
        .pid = linux.getpid(),
        .arguments = arguments,
        .kept_variable = init.environ_map.get("RELAUNCH_TEST_KEPT"),
        .inherited_descriptor_open = linux.errno(linux.fcntl(inherited_descriptor, linux.F.GETFD, 0)) == .SUCCESS,
        .predecessor_exited = if (cwd.access(init.io, exited_marker, .{})) |_| true else |_| false,
    };
    try std.Io.File.stdout().writeStreamingAll(init.io, try std.fmt.allocPrint(arena, "{f}\n", .{std.json.fmt(report, .{})}));
    // A successor starts here again with the same arguments.
    if (cwd.access(init.io, started_marker, .{})) |_| return 4 else |_| {}
    try cwd.writeFile(init.io, .{ .sub_path = started_marker, .data = "" });
    if (std.mem.eql(u8, mode, "restart-after-input")) {
        var byte: [1]u8 = undefined;
        if (linux.read(0, &byte, 1) != 1) return error.TestInputUnavailable;
    }
    if (!std.mem.eql(u8, mode, "exit")) relaunch.request();
    const exit_status = relaunch.completeAfterExit(init, 3);
    // Stay long enough for a successor that did not wait to be caught.
    try init.io.sleep(.fromMilliseconds(300), .awake);
    try cwd.writeFile(init.io, .{ .sub_path = exited_marker, .data = "" });
    return exit_status;
}
