//! Process-wide Sentry client; Qt adapters supply paths and upstream metadata.
const std = @import("std");
const c = @cImport({
    @cInclude("sentry.h");
});

pub const Config = struct {
    dsn: [:0]const u8,
    database: [:0]const u8,
    release: [:0]const u8,
    upstream_version: [:0]const u8,
};
var active = std.atomic.Value(bool).init(false);

pub fn enabled() bool {
    return active.load(.acquire);
}

pub fn enable(config: Config) bool {
    if (enabled()) return true;
    if (config.dsn.len == 0 or config.database.len == 0) return false;
    const options = c.sentry_options_new() orelse return false;
    c.sentry_options_set_dsn(options, config.dsn);
    c.sentry_options_set_database_path(options, config.database);
    c.sentry_options_set_release(options, config.release);
    c.sentry_options_set_environment(options, "release");
    c.sentry_options_set_require_user_consent(options, 1);
    c.sentry_options_set_auto_session_tracking(options, 0);
    c.sentry_options_set_shutdown_timeout(options, 2000);
    // sentry_init consumes options on success and failure.
    if (c.sentry_init(options) != 0) return false;
    c.sentry_set_tag("preform.upstream_version", config.upstream_version);
    c.sentry_user_consent_give();
    active.store(true, .release);
    return true;
}

pub fn disable() void {
    if (!active.swap(false, .acq_rel)) return;
    // Revoke before closing: closing alone flushes pending reports.
    c.sentry_user_consent_revoke();
    _ = c.sentry_close();
}

pub fn shutdown() void {
    if (active.swap(false, .acq_rel)) _ = c.sentry_close();
}

pub fn breadcrumb(level: [:0]const u8, message: []const u8) void {
    if (!enabled()) return;
    const value = c.sentry_value_new_breadcrumb_n("default", 7, message.ptr, message.len);
    _ = c.sentry_value_set_by_key(value, "category", c.sentry_value_new_string("qt"));
    _ = c.sentry_value_set_by_key(value, "level", c.sentry_value_new_string(level));
    c.sentry_add_breadcrumb(value);
}

pub fn captureMessage(message: [:0]const u8) void {
    if (!enabled()) return;
    _ = c.sentry_capture_event(c.sentry_value_new_message_event(c.SENTRY_LEVEL_ERROR, "preform-linux", message));
}

pub fn flush(timeout_ms: u64) bool {
    return enabled() and c.sentry_flush(timeout_ms) == 0;
}
