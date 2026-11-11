const std = @import("std");
const restart = @import("app/flatpak_restart.zig");

pub fn main(init: std.process.Init) u8 {
    const exit_status = restart.runForLauncher(init) catch |failure| return fail(@errorName(failure));
    return exit_status orelse fail("launcher_request_absent");
}

fn fail(code: []const u8) u8 {
    std.debug.print("{{\"event\":\"test_failure\",\"case\":\"flatpak_relaunch\",\"code\":\"{s}\"}}\n", .{code});
    return 2;
}
