const std = @import("std");
const reporting = @import("crash_reporting");
const c = @cImport({
    @cInclude("stdlib.h");
    @cInclude("signal.h");
    @cInclude("sys/resource.h");
});

fn env(key: [:0]const u8) ![:0]const u8 {
    const value = c.getenv(key);
    if (value == null) return error.MissingProbeSetting;
    return std.mem.span(value);
}

pub fn main() !void {
    const limit: c.struct_rlimit = .{ .rlim_cur = 0, .rlim_max = 0 };
    if (c.setrlimit(c.RLIMIT_CORE, &limit) != 0) return error.CoreLimitFailed;
    const mode = try env("PREFORM_PROBE_MODE");
    const config: reporting.Config = .{
        .dsn = try env("PREFORM_PROBE_DSN"),
        .database = try env("PREFORM_PROBE_DATABASE"),
        .release = "preform-linux-tests@1",
        .upstream_version = "test-upstream",
    };
    if (std.mem.eql(u8, mode, "invalid")) {
        if (reporting.enable(config) or reporting.enabled()) return error.InvalidDatabaseAccepted;
        return;
    }
    if (!reporting.enable(config)) return error.ReporterInitializationFailed;
    defer reporting.shutdown();
    if (!reporting.enable(config)) return error.RepeatedInitializationFailed;
    if (std.mem.eql(u8, mode, "event")) {
        reporting.breadcrumb("warning", "synthetic Qt warning");
        reporting.captureMessage("synthetic crash-reporter event");
        if (!reporting.flush(10000)) return error.ReportFlushFailed;
    } else if (std.mem.eql(u8, mode, "disabled")) {
        reporting.disable();
        reporting.disable();
        if (reporting.enabled()) return error.ReporterStillEnabled;
        reporting.captureMessage("revoked event must not be transmitted");
    } else if (std.mem.eql(u8, mode, "crash")) {
        _ = c.raise(c.SIGSEGV);
        return error.FatalSignalWasIgnored;
    } else if (std.mem.eql(u8, mode, "recover")) {
        if (!reporting.flush(10000)) return error.CrashFlushFailed;
    } else return error.UnknownProbeMode;
}
