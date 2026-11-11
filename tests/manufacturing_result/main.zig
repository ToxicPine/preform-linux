const std = @import("std");
const qt = @import("libqt6zig");
const Vendor = @import("native/vendor.zig").Vendor;
const UploadResult = @import("manufacturing/upload_result.zig").UploadResult;
const relay = @import("qt/relay.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub const std_options: std.Options = .{ .logFn = log };
fn log(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_result\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingManufacturingResultArgument;
}

const Notifications = struct {
    data: usize = 0,
    finished: usize = 0,
    fn dataChanged(self: *Notifications) void {
        self.data += 1;
    }
    fn finishedChanged(self: *Notifications) void {
        self.finished += 1;
    }
    fn connect(self: *Notifications, future: qt.QObject, context: qt.QObject) !void {
        if (!relay.onSignal(future, "dataChanged()", context, self, "manufacturing_result_test", dataChanged) or
            !relay.onSignal(future, "isFinishedChanged()", context, self, "manufacturing_result_test", finishedChanged))
            return error.ManufacturingResultNotificationConnectionFailed;
    }
    fn verify(self: Notifications, expected: usize, comptime owner: []const u8) !void {
        if (self.data != expected or self.finished != expected) {
            std.debug.print("{{\"event\":\"notification_counts\",\"case\":\"manufacturing_result\",\"owner\":\"" ++ owner ++ "\",\"expected\":{d},\"data\":{d},\"finished\":{d}}}\n", .{ expected, self.data, self.finished });
            return error.ManufacturingResultNotificationCountChanged;
        }
    }
};

fn finished(future: qt.QObject) bool {
    const value = future.property("isFinished");
    defer value.delete();
    return value.toBool();
}

fn verifyValue(future: qt.QObject, url: qt.QUrl, expected_message: []const u8) !void {
    if (!finished(future)) return error.ManufacturingResultNotFinished;
    const value = future.property("data");
    defer value.delete();
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.ManufacturingResultDataMissing;
    const object = qt.QObject{ .ptr = @ptrCast(pointer) };
    if (!object.inherits("PreForm::Task::UrlResult")) return error.ManufacturingResultDataTypeChanged;
    const destination = object.property("url");
    defer destination.delete();
    const actual_url = destination.toString(std.heap.c_allocator);
    defer std.heap.c_allocator.free(actual_url);
    const expected_url = url.toString(std.heap.c_allocator);
    defer std.heap.c_allocator.free(expected_url);
    const error_value = object.property("errorString");
    defer error_value.delete();
    const text = error_value.toString(std.heap.c_allocator);
    defer std.heap.c_allocator.free(text);
    if (!std.mem.eql(u8, actual_url, expected_url) or !std.mem.eql(u8, text, expected_message))
        return error.ManufacturingResultValuesChanged;
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    if (!qt.QResource.registerResource(try argument(args, "--resources"))) return error.ResourceRegistrationFailed;
    var vendor = try Vendor.open(init, try argument(args, "--vendor-library"));
    defer vendor.deinit();
    try vendor.registerTypes();
    const type_id = @import("qt/abi.zig").preform_register_meta_type(vendor.library.pointer(*const anyopaque, @import("server_registry").objects.url_future.meta_type));
    const meta = qt.QMetaType.new4(type_id);
    defer meta.delete();
    if (!meta.isValid()) return error.NativeUrlFutureTypeUnavailable;
    const context = qt.QObject.new();
    defer context.delete();
    if (UploadResult.retain(vendor.library, context)) |unexpected| {
        unexpected.deinit();
        return error.NonFutureManufacturingResultAccepted;
    } else |failure| if (failure != error.ExpectedUnfinishedManufacturingUrlResult) return failure;

    inline for (.{ false, true }) |destroy_caller| {
        const storage = qt.QMetaType.create(meta.id()) orelse return error.NativeUrlFutureCreationFailed;
        var caller: ?qt.QObject = .{ .ptr = @ptrCast(storage) };
        defer if (caller != null) qt.QMetaType.destroy(meta.id(), storage);
        if (finished(caller.?)) return error.NewManufacturingResultAlreadyFinished;
        const result = try UploadResult.retain(vendor.library, caller.?);
        defer result.deinit();
        const sibling = try UploadResult.retain(vendor.library, result.future);
        defer sibling.deinit();
        var result_changes: Notifications = .{};
        var sibling_changes: Notifications = .{};
        var caller_changes: Notifications = .{};
        try caller_changes.connect(caller.?, context);
        try result_changes.connect(result.future, context);
        try sibling_changes.connect(sibling.future, context);
        if (destroy_caller) {
            qt.QMetaType.destroy(meta.id(), storage);
            caller = null;
        }
        const url = qt.QUrl.new3("https://example.invalid/checkout?id=local-fixture");
        defer url.delete();
        const message = if (destroy_caller) "Upload fixture λ" else "";
        try result.finish(url, message);
        try verifyValue(result.future, url, message);
        try verifyValue(sibling.future, url, message);
        if (caller) |future| try verifyValue(future, url, message);
        qt.QCoreApplication.processEvents();
        try result_changes.verify(if (destroy_caller) 1 else 0, "result");
        try sibling_changes.verify(0, "sibling");
        try caller_changes.verify(if (destroy_caller) 0 else 1, "caller");
        if (UploadResult.retain(vendor.library, result.future)) |unexpected| {
            unexpected.deinit();
            return error.FinishedManufacturingResultAccepted;
        } else |failure| if (failure != error.ExpectedUnfinishedManufacturingUrlResult) return failure;
        if (result.finish(url, "overwrite")) |_| {
            return error.ManufacturingResultCompletedTwice;
        } else |failure| if (failure != error.NativeManufacturingUploadResultCompletionFailed) return failure;
        try verifyValue(sibling.future, url, message);
        qt.QCoreApplication.processEvents();
        try result_changes.verify(if (destroy_caller) 1 else 0, "result");
        try sibling_changes.verify(0, "sibling");
        try caller_changes.verify(if (destroy_caller) 0 else 1, "caller");
    }
}
