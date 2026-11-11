const std = @import("std");
const qt = @import("libqt6zig");
const relay = @import("qt/relay.zig");
const transport = @import("collection/upload.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"collection_upload\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

const Scenario = enum { accepted, rejected, malformed, missing_status, invalid_fields, missing_url, request_error, upload_error, disconnected, cancel_request, cancel_upload };
const Fixture = struct {
    allocator: std.mem.Allocator,
    context: qt.QObject,
    loop: qt.QEventLoop,
    deadline: qt.QTimer,
    cancellation: qt.QTimer,
    endpoint: []const u8,
    form: []const u8,
    upload: ?*transport.Upload = null,
    scenario: Scenario = .accepted,
    completions: usize = 0,
    canceled: bool = false,
    failure: ?anyerror = null,

    fn start(self: *Fixture, scenario: Scenario) !void {
        self.scenario = scenario;
        self.completions = 0;
        self.canceled = false;
        self.failure = null;
        const endpoint = try std.fmt.allocPrint(self.allocator, "{s}/{s}/request", .{ self.endpoint, @tagName(scenario) });
        defer self.allocator.free(endpoint);
        self.upload = try transport.Upload.start(self.allocator, .{
            .endpoint = endpoint,
            .form_path = self.form,
            .job_id = "12345678-1234-1234-1234-123456789abc",
            .material_code = "FLGPBK05",
            .machine_type_id = "FORM-4-0",
            .completion = complete,
            .context = self,
        });
        const canceling = scenario == .cancel_request or scenario == .cancel_upload;
        self.deadline.start(if (canceling) 1500 else 30000);
        if (canceling) self.cancellation.start(50);
        _ = self.loop.exec();
        self.deadline.stop();
        self.cancellation.stop();
        if (self.upload) |upload| upload.deinit();
        self.upload = null;
        if (self.failure) |failure| return failure;
        if (self.completions != (if (canceling) @as(usize, 0) else 1)) return error.CollectionCompletionCount;
        if (canceling and !self.canceled) return error.CollectionCancellationNotExercised;
    }

    fn deadlineReached(self: *Fixture) void {
        if (!self.canceled) self.failure = error.CollectionRequestTimeout;
        self.loop.quit();
    }

    fn cancel(self: *Fixture) void {
        const upload = self.upload orelse return;
        const stage: transport.Stage = if (self.scenario == .cancel_request) .request else .upload;
        if (upload.stage != stage) return;
        self.upload = null;
        upload.deinit();
        self.canceled = true;
        self.cancellation.stop();
    }

    fn complete(data: *anyopaque, result: transport.Result) void {
        const self: *Fixture = @ptrCast(@alignCast(data));
        self.completions += 1;
        if (self.upload) |upload| upload.deinit();
        self.upload = null;
        // Completion metadata must survive deleting its sender in the callback.
        self.validate(result) catch |failure| {
            self.failure = failure;
        };
        self.loop.quit();
    }

    fn validate(self: *Fixture, result: transport.Result) !void {
        switch (self.scenario) {
            .accepted => switch (result) {
                .uploaded => |value| if (!std.mem.eql(u8, value.uri, "s3://fixture/scene.form") or !std.mem.eql(u8, value.key, "scene.form")) return error.CollectionUploadMetadata,
                else => return error.CollectionUploadFailed,
            },
            .rejected => switch (result) {
                .rejected => |reason| if (!std.mem.eql(u8, reason, "Fixture quota")) return error.CollectionRejectionReason,
                else => return error.CollectionRejectionLost,
            },
            .request_error, .upload_error, .disconnected => switch (result) {
                .failed => |failure| if (failure.code != error.CollectionNetworkRequestFailed or failure.network_code == 0 or failure.message.len == 0) return error.CollectionNetworkFailureLost,
                else => return error.CollectionNetworkFailureAccepted,
            },
            .malformed, .missing_status, .invalid_fields, .missing_url => switch (result) {
                .failed => |failure| {
                    if (failure.network_code != 0) return error.CollectionParseReportedAsNetwork;
                    if (self.scenario == .invalid_fields and failure.code != error.InvalidCollectionField) return error.CollectionNonStringFieldAccepted;
                    if ((self.scenario == .missing_status or self.scenario == .missing_url) and failure.code != error.MissingCollectionField) return error.CollectionRequiredFieldAccepted;
                },
                else => return error.CollectionMalformedReplyAccepted,
            },
            .cancel_request, .cancel_upload => return error.CanceledCollectionCompleted,
        }
    }
};

fn argument(args: []const [:0]u8, name: []const u8) ![]const u8 {
    for (args, 0..) |arg, index| {
        if (std.mem.eql(u8, arg, name) and index + 1 < args.len)
            return args[index + 1];
    }
    return error.CollectionFixtureArgumentMissing;
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    var fixture: Fixture = .{
        .allocator = init.gpa,
        .context = qt.QObject.new(),
        .loop = qt.QEventLoop.new(),
        .deadline = undefined,
        .cancellation = undefined,
        .endpoint = try argument(args, "--endpoint"),
        .form = try argument(args, "--form"),
    };
    defer fixture.context.delete();
    defer fixture.loop.delete();
    fixture.deadline = qt.QTimer.new2(fixture.context);
    fixture.deadline.setSingleShot(true);
    fixture.cancellation = qt.QTimer.new2(fixture.context);
    if (!relay.onSignal(fixture.deadline, "timeout()", fixture.context, &fixture, "collection_upload_test", Fixture.deadlineReached) or
        !relay.onSignal(fixture.cancellation, "timeout()", fixture.context, &fixture, "collection_upload_test", Fixture.cancel))
        return error.CollectionFixtureConnectionFailed;
    for (std.enums.values(Scenario)) |scenario| try fixture.start(scenario);
    const missing = transport.Upload.start(init.gpa, .{
        .form_path = "missing-collection.form",
        .job_id = "12345678-1234-1234-1234-123456789abc",
        .material_code = "FLGPBK05",
        .machine_type_id = "FORM-4-0",
        .completion = Fixture.complete,
        .context = &fixture,
    });
    if (missing) |unexpected| {
        unexpected.deinit();
        return error.CollectionMissingFileAccepted;
    } else |failure| if (failure != error.CollectionFormOpenFailed) return failure;
}
