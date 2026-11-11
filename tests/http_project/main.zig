const std = @import("std");
const qt = @import("libqt6zig");
const Vendor = @import("native/vendor.zig").Vendor;
const Services = @import("services.zig").Services;
const qml = @import("qt/object.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;
extern fn preform_test_http_project_start(usize, qt.QObject, qt.QObject, qt.QObject, [*:0]const u8, i32) callconv(.c) ?*anyopaque;
extern fn preform_test_http_project_stop(*anyopaque) callconv(.c) void;

pub const std_options: std.Options = .{ .logFn = log };
fn log(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"http_project\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}
fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingHttpProjectArgument;
}
fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    qt.QCoreApplication.setAttribute(qt.qnamespace_enums.ApplicationAttribute.AA_ShareOpenGLContexts);
    const app = qt.QApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    qt.QCoreApplication.setApplicationName("Morpfer");
    qt.QCoreApplication.setOrganizationName("Morpfer");
    if (!qt.QResource.registerResource(try argument(args, "--resources"))) return error.ResourceRegistrationFailed;
    var vendor = try Vendor.open(init, try argument(args, "--vendor-library"));
    defer vendor.deinit();
    try vendor.registerTypes();
    const services = try Services.create(init.gpa, vendor.library, &vendor.plugin_manager);
    defer services.destroy(init.gpa);
    const history = try @import("project/history.zig").createSingleton();
    defer history.delete();
    const server = try @import("http/server.zig").createSingleton(vendor.library, &services.api, .{ .ptr = @ptrCast(services.project_info.object.?) }, .{ .ptr = @ptrCast(services.scene_manager.object.?) }, history);
    defer server.delete();
    const lifecycle = try @import("app/lifecycle.zig").createSingleton();
    defer lifecycle.delete();
    const initialized = try qml.invoke(lifecycle, "completeDeferredInit()", &.{});
    initialized.delete();
    const port = try std.fmt.parseInt(i32, try argument(args, "--http-port"), 10);
    const fixture = preform_test_http_project_start(vendor.library.base, .{ .ptr = @ptrCast(services.project_info.object.?) }, history, server, try argument(args, "--output-root"), port) orelse return error.HttpProjectFixtureFailed;
    defer preform_test_http_project_stop(fixture);
    if (qt.QCoreApplication.exec() != 0) return error.HttpProjectEventLoopFailed;
}
