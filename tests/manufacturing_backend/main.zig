const std = @import("std");
const qt = @import("libqt6zig");
const relay = @import("qt/relay.zig");
const transport = @import("manufacturing/backend.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;
extern "c" fn setenv([*:0]const u8, [*:0]const u8, c_int) c_int;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_backend\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

const Scenario = enum { accepted, anonymous, unsupported, rejected, malformed, http_error, disconnected, canceled };
const Fixture = struct {
    backend: transport.Backend,
    context: qt.QObject,
    loop: qt.QEventLoop,
    deadline: qt.QTimer,
    cancellation: qt.QTimer,
    request: ?*transport.QuoteRequest = null,
    scenario: Scenario = .accepted,
    failure: ?anyerror = null,
    completions: usize = 0,
    canceled: bool = false,

    fn start(self: *Fixture, scenario: Scenario) !void {
        self.scenario = scenario;
        self.completions = 0;
        self.canceled = false;
        self.failure = null;
        const source = try std.fmt.allocPrint(self.backend.allocator, "{{\"case\":\"{s}\",\"quantity\":3,\"material\":\"FLGPBK05\"}}", .{@tagName(scenario)});
        defer self.backend.allocator.free(source);
        const document = qt.QJsonDocument.fromJson(source);
        defer document.delete();
        const description = document.toVariant();
        defer description.delete();
        self.request = try self.backend.startQuote(description, if (scenario == .anonymous) "" else "fixture-token", complete, self);
        self.deadline.start(if (scenario == .canceled) 1500 else 30000);
        if (scenario == .canceled) self.cancellation.start(200);
        _ = self.loop.exec();
        self.deadline.stop();
        self.cancellation.stop();
        if (self.request) |request| {
            request.deinit();
            self.request = null;
        }
        if (self.failure) |failure| return failure;
        if (self.completions != (if (scenario == .canceled) @as(usize, 0) else 1))
            return error.ManufacturingCompletionCountChanged;
        if (scenario == .canceled and !self.canceled) return error.ManufacturingCancellationNotExercised;
    }

    fn deadlineReached(self: *Fixture) void {
        if (self.scenario != .canceled) self.failure = error.ManufacturingRequestTimedOut;
        self.loop.quit();
    }

    fn cancelRequest(self: *Fixture) void {
        if (self.request) |request| {
            self.request = null;
            request.deinit();
            self.canceled = true;
        }
    }

    fn complete(data: *anyopaque, result: transport.QuoteResult) void {
        const self: *Fixture = @ptrCast(@alignCast(data));
        self.completions += 1;
        // Exercise destruction from within finished(), as the manager does
        // when replacing a completed quote with the next scene's request.
        if (self.request) |request| request.deinit();
        self.request = null;
        self.validate(result) catch |failure| {
            self.failure = failure;
        };
        self.loop.quit();
    }

    fn validate(self: *Fixture, result: transport.QuoteResult) !void {
        switch (self.scenario) {
            .accepted, .anonymous => {
                const quote = switch (result) {
                    .reply => |reply| switch (reply) {
                        .quoted => |quote| quote,
                        else => return error.ExpectedManufacturingQuote,
                    },
                    else => return error.ManufacturingRequestFailed,
                };
                if (quote.price != 12.5 or quote.lead_time_days != 7 or !std.mem.eql(u8, quote.custom_text, "Local λ"))
                    return error.ManufacturingNetworkQuoteChanged;
            },
            .unsupported, .rejected => {
                const rejection = switch (result) {
                    .reply => |reply| switch (reply) {
                        .rejected => |value| value,
                        else => return error.ExpectedManufacturingRejection,
                    },
                    else => return error.ManufacturingRejectionLost,
                };
                if (rejection.material_unsupported != (self.scenario == .unsupported) or rejection.message.len == 0)
                    return error.ManufacturingRejectionClassificationChanged;
            },
            .malformed => switch (result) {
                .failed => |failure| if (failure.code != error.EmptyManufacturingQuoteReply or failure.network_code != 0)
                    return error.ManufacturingMalformedReplyChanged,
                else => return error.ManufacturingMalformedReplyAccepted,
            },
            .http_error, .disconnected => switch (result) {
                .failed => |failure| if (failure.code != error.ManufacturingNetworkRequestFailed or failure.network_code == 0 or failure.message.len == 0)
                    return error.ManufacturingNetworkFailureChanged,
                else => return error.ManufacturingNetworkFailureAccepted,
            },
            .canceled => return error.CanceledManufacturingRequestCompleted,
        }
    }
};

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    var fixture: Fixture = .{
        .backend = try transport.Backend.init(init.gpa),
        .context = qt.QObject.new(),
        .loop = qt.QEventLoop.new(),
        .deadline = undefined,
        .cancellation = undefined,
    };
    defer fixture.backend.deinit();
    defer fixture.context.delete();
    defer fixture.loop.delete();
    fixture.deadline = qt.QTimer.new2(fixture.context);
    fixture.deadline.setSingleShot(true);
    fixture.cancellation = qt.QTimer.new2(fixture.context);
    fixture.cancellation.setSingleShot(true);
    if (!relay.onSignal(fixture.deadline, "timeout()", fixture.context, &fixture, "manufacturing_backend_test", Fixture.deadlineReached) or
        !relay.onSignal(fixture.cancellation, "timeout()", fixture.context, &fixture, "manufacturing_backend_test", Fixture.cancelRequest))
        return error.ManufacturingFixtureConnectionFailed;
    // The backend must retain the override it read at creation, just as the
    // desktop's cached endpoint does. No request may reach this later value.
    if (setenv("PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT", "http://127.0.0.1:1", 1) != 0)
        return error.ManufacturingFixtureEnvironmentFailed;
    for (std.enums.values(Scenario)) |scenario| try fixture.start(scenario);
}
