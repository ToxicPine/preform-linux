const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("qt/object.zig");
const navigation = @import("dashboard/page_state.zig");
const Vendor = @import("native/vendor.zig").Vendor;
const cache_module = @import("app/file_open.zig");
const allocator = std.heap.c_allocator;
const State = navigation.State;
extern "c" fn write(c_int, [*]const u8, usize) isize;
extern fn preform_test_page_set_info(qt.QObject, qt.QVariant) callconv(.c) c_int;
extern fn preform_test_page_set_token(qt.QObject, *const anyopaque) callconv(.c) c_int;
extern fn preform_test_page_observe(qt.QObject, [*:0]const u8, [*:0]const u8) callconv(.c) ?*anyopaque;
extern fn preform_test_page_watch(qt.QObject) callconv(.c) ?*anyopaque;
extern fn preform_test_page_contract(qt.QObject, qt.QUrl) callconv(.c) c_int;
extern fn preform_test_page_enum(qt.QObject) callconv(.c) c_int;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"page_state\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}
fn expect(ok: bool, code: anyerror) !void {
    if (!ok) return code;
}
fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    return error.MissingPageTestArgument;
}
fn manager(reference: *const navigation.Reference) qt.QObject {
    return .{ .ptr = @ptrCast(reference.manager.object.?) };
}
fn integer(object: qt.QObject, name: [:0]const u8) i32 {
    const value = object.property(name);
    defer value.delete();
    return value.toInt();
}
fn yes(object: qt.QObject, name: [:0]const u8) bool {
    const value = object.property(name);
    defer value.delete();
    return value.toBool();
}
fn token(object: qt.QObject, text: []const u8) !void {
    const value = qt.QVariant.new24(text);
    defer value.delete();
    try expect(preform_test_page_set_token(object, value.constData().?) == 1, error.NativeTokenUpdateFailed);
}
fn info(object: qt.QObject, known: bool) !void {
    const json = qt.QJsonDocument.fromJson("{}");
    defer json.delete();
    const value = if (known) json.toVariant() else qt.QVariant.new();
    defer value.delete();
    try expect(preform_test_page_set_info(object, value) == 1, error.NativeUserInfoUpdateFailed);
}
fn observe(object: qt.QObject, signal: [:0]const u8, property: [:0]const u8) !qt.QObject {
    return .{ .ptr = @ptrCast(preform_test_page_observe(object, signal, property) orelse return error.PageObserverUnavailable) };
}
fn invoke(object: qt.QObject, method: [:0]const u8) !void {
    const result = try qml.invoke(object, method, &.{});
    result.delete();
}
fn state(object: qt.QObject, expected: State) !void {
    try expect(integer(object, "currentState") == @intFromEnum(expected), error.PageStateMismatch);
}
fn notifications(observer: qt.QObject, expected: []const i32) !void {
    const value = observer.property("values");
    defer value.delete();
    const values = value.toList(allocator);
    defer {
        for (values) |item| item.delete();
        allocator.free(values);
    }
    try expect(values.len == expected.len, error.PageNotificationCountMismatch);
    for (values, expected) |item, target| try expect(item.toInt() == target, error.PageNotificationOrderMismatch);
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    qt.QCoreApplication.setOrganizationName("Morpfer");
    qt.QCoreApplication.setApplicationName("Morpfer");
    var vendor = try Vendor.open(init, try argument(args, "--vendor-library"));
    defer vendor.deinit();
    var reference: navigation.Reference = .{ .library = .{ .base = vendor.library.base }, .manager = .{} };
    reference.library.function(.create_dashboard)(&reference.manager);
    defer reference.manager.release(reference.library);
    reference.library.function(.initialize_dashboard)(reference.manager.object.?, false, false);
    const source = manager(&reference);
    const cache = try cache_module.createSingleton();
    defer cache.delete();
    const settings = qt.QSettings.new5();
    defer settings.delete();
    settings.beginGroup("UiPreferencesRegistry");
    const Case = struct { enabled: ?bool = null, until: i64 = 0, known: bool = false, expected: State };
    const now = qt.QDateTime.currentMSecsSinceEpoch();
    const cases = [_]Case{
        .{ .expected = .Login },
        .{ .enabled = false, .expected = .Home },
        .{ .enabled = true, .until = now + 60_000, .expected = .Home },
        .{ .enabled = true, .until = now - 1, .expected = .Login },
        .{ .known = true, .expected = .Home },
    };
    for (cases) |case| {
        settings.remove("loginScreenOnStart");
        if (case.enabled) |enabled| {
            const value = qt.QVariant.new8(enabled);
            defer value.delete();
            settings.setValue("loginScreenOnStart", value);
        }
        const until = qt.QVariant.new6(@intCast(case.until));
        defer until.delete();
        settings.setValue("loginScreenDismissedUntil", until);
        try info(source, case.known);
        const page = try navigation.create(&reference, cache);
        defer page.delete();
        try expect(integer(page, "initialState") == @intFromEnum(case.expected), error.InitialPageStateMismatch);
        try state(page, case.expected);
        try expect(preform_test_page_enum(page) == 1, error.PageEnumContractMismatch);
    }
    settings.remove("loginScreenOnStart");
    settings.remove("loginScreenDismissedUntil");
    try info(source, false);
    const page = try navigation.create(&reference, cache);
    defer page.delete();
    const changes = try observe(page, "2currentStateChanged()", "currentState");
    defer changes.delete();
    try invoke(page, "qml_requestLogin()");
    try invoke(page, "qml_requestDashboard()");
    try state(page, .Login);
    try notifications(changes, &.{});
    try invoke(page, "qml_requestHome()");
    try invoke(page, "qml_requestHome()");
    try invoke(source, "loggedIn()");
    try state(page, .Home);
    try notifications(changes, &.{0});
    try invoke(page, "qml_requestLogin()");
    try token(source, "fixture");
    try state(page, .Login);
    try notifications(changes, &.{ 0, 1 });
    try invoke(source, "loggedIn()");
    try state(page, .Home);
    try invoke(page, "qml_requestLogin()");
    try invoke(page, "qml_requestDashboard()");
    try state(page, .Dashboard);
    try token(source, "");
    try invoke(source, "sessionEnded()");
    try state(page, .Dashboard);
    try invoke(page, "qml_requestDashboard()");
    try state(page, .Login);
    try token(source, "fixture");
    try invoke(source, "loggedIn()");
    try invoke(source, "loggedIn()");
    try state(page, .Dashboard);
    try notifications(changes, &.{ 0, 1, 0, 2, 1, 2 });
    try token(source, "");
    try invoke(page, "qml_requestHome()");
    try invoke(page, "qml_requestDashboard()");
    try invoke(page, "qml_requestLogin()");
    try token(source, "fixture");
    try invoke(source, "loggedIn()");
    try state(page, .Home);
    try notifications(changes, &.{ 0, 1, 0, 2, 1, 2, 0, 1, 0 });
    try expect(integer(page, "initialState") == @intFromEnum(State.Login), error.InitialPageStateChanged);

    const errors = try observe(source, "2errorChanged()", "error");
    defer errors.delete();
    const url = qt.QUrl.new3("preform://login");
    defer url.delete();
    try cache_module.add(cache, url);
    try expect(integer(errors, "count") == 0, error.LoginUrlHandledOutsideLogin);
    try token(source, "");
    try invoke(page, "qml_requestLogin()");
    try cache_module.add(cache, url);
    try expect(integer(errors, "count") == 1 and !yes(source, "isLoggingIn"), error.NativeOAuthValidationNotInvoked);
    try state(page, .Login);
    const saved = try qml.invoke(cache, "getLoginUrl()", &.{});
    defer saved.delete();
    const saved_url = qt.QUrl{ .ptr = @ptrCast(@constCast(saved.constData().?)) };
    const text = saved_url.toString(allocator);
    defer allocator.free(text);
    try expect(std.mem.eql(u8, text, "preform://login"), error.LoginUrlConsumed);

    var owned: navigation.Reference = .{ .library = reference.library, .manager = .{} };
    owned.library.function(.create_dashboard)(&owned.manager);
    defer owned.manager.release(owned.library);
    owned.library.function(.initialize_dashboard)(owned.manager.object.?, false, false);
    const raw = manager(&owned);
    const lifetime = qt.QObject{ .ptr = @ptrCast(preform_test_page_watch(raw) orelse return error.LifetimeObserverUnavailable) };
    defer lifetime.delete();
    var retained: ?qt.QObject = try navigation.create(&owned, cache);
    defer if (retained) |object| object.delete();
    owned.manager.release(owned.library);
    try expect(yes(lifetime, "alive"), error.DashboardNotRetained);
    try token(raw, "fixture");
    try invoke(retained.?, "qml_requestDashboard()");
    try state(retained.?, .Dashboard);
    retained.?.delete();
    retained = null;
    try expect(!yes(lifetime, "alive"), error.DashboardNotReleased);

    const path = try std.fmt.allocPrint(init.arena.allocator(), "{s}/contract.json", .{try argument(args, "--output-root")});
    const output = qt.QUrl.fromLocalFile(path);
    defer output.delete();
    try expect(preform_test_page_contract(page, output) == 1, error.PageContractWriteFailed);
}
