const std = @import("std");
const qt = @import("libqt6zig");
const relay = @import("qt/relay.zig");
const transport = @import("manufacturing/backend.zig");
const uploading = @import("manufacturing/upload.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_upload\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}
const Scenario = enum {
    success,
    anonymous,
    missing_guid,
    numeric_checkout,
    empty_checkout,
    invalid_part,
    missing_url,
    part_error,
    form_error,
    checkout_error,
    invalid_checkout,
    missing_checkout,
    cancel_part,
    cancel_form,
    cancel_checkout,
    drop_on_form,
    drop_on_checkout,
};

const Fixture = struct {
    backend: transport.Backend,
    context: qt.QObject,
    loop: qt.QEventLoop,
    deadline: qt.QTimer,
    cancellation: qt.QTimer,
    form: []const u8,
    preview: []const u8,
    upload: ?*uploading.Upload = null,
    scenario: Scenario = .success,
    failure: ?anyerror = null,
    completions: usize = 0,
    canceled: bool = false,
    stages: usize = 0,

    fn canceledScenario(self: Fixture) bool {
        return switch (self.scenario) {
            .cancel_part, .cancel_form, .cancel_checkout, .drop_on_form, .drop_on_checkout => true,
            else => false,
        };
    }

    fn fields(self: Fixture) !qt.QVariant {
        const allocator = self.backend.allocator;
        const blob = try std.json.Stringify.valueAlloc(allocator, .{ .scenario = @tagName(self.scenario), .label = "Fixture λ" }, .{});
        defer allocator.free(blob);
        const json = try std.json.Stringify.valueAlloc(allocator, .{
            .file_name = "scene.form",
            .file_type = "FORM",
            .machine_type_id = "FORM-4-0",
            .volume_ml = "0.125",
            .unsupported_volume_ml = "0.125",
            .size_width_mm = "5.0262",
            .size_height_mm = "5.0262",
            .size_depth_mm = "5",
            .model_data_blob = blob,
        }, .{});
        defer allocator.free(json);
        const document = qt.QJsonDocument.fromJson(json);
        defer document.delete();
        return document.toVariant();
    }

    fn start(self: *Fixture, scenario: Scenario) !void {
        self.scenario = scenario;
        self.failure = null;
        self.completions = 0;
        self.canceled = false;
        self.stages = 0;
        const value = try self.fields();
        defer value.delete();
        self.upload = try uploading.Upload.start(self.backend, .{
            .fields = value,
            .form_path = self.form,
            .preview_path = self.preview,
            .token = if (scenario == .anonymous) "" else "fixture-token",
            .completion = complete,
            .stage_changed = stageChanged,
            .context = self,
        });
        self.deadline.start(if (self.canceledScenario()) 1500 else 30000);
        if (scenario == .cancel_part) self.cancellation.start(200);
        _ = self.loop.exec();
        self.deadline.stop();
        self.cancellation.stop();
        if (self.upload) |upload| upload.deinit();
        self.upload = null;
        if (self.failure) |failure| return failure;
        if (self.completions != (if (self.canceledScenario()) @as(usize, 0) else 1))
            return error.ManufacturingUploadCompletionCountChanged;
        if (self.canceledScenario() and !self.canceled) return error.ManufacturingUploadCancellationNotExercised;
    }

    fn deadlineReached(self: *Fixture) void {
        if (!self.canceledScenario()) self.failure = error.ManufacturingUploadTimedOut;
        self.loop.quit();
    }

    fn cancel(self: *Fixture) void {
        if (self.upload) |upload| {
            self.upload = null;
            upload.deinit();
            self.canceled = true;
        }
    }

    fn stageChanged(data: *anyopaque, stage: uploading.Stage) void {
        const self: *Fixture = @ptrCast(@alignCast(data));
        self.stages += 1;
        if ((self.stages == 1 and stage != .form) or (self.stages == 2 and stage != .checkout) or self.stages > 2)
            self.failure = error.ManufacturingUploadStageOrderChanged;
        if ((self.scenario == .cancel_form and stage == .form) or (self.scenario == .cancel_checkout and stage == .checkout))
            self.cancellation.start(200);
        if ((self.scenario == .drop_on_form and stage == .form) or (self.scenario == .drop_on_checkout and stage == .checkout)) {
            self.cancel();
            self.loop.quit();
        }
    }

    fn complete(data: *anyopaque, result: uploading.Result) void {
        const self: *Fixture = @ptrCast(@alignCast(data));
        self.completions += 1;
        // The transport must permit its owner to replace/destroy it here.
        if (self.upload) |upload| upload.deinit();
        self.upload = null;
        self.validate(result) catch |failure| {
            self.failure = failure;
        };
        self.loop.quit();
    }

    fn validate(self: *Fixture, result: uploading.Result) !void {
        if (self.canceledScenario()) return error.CanceledManufacturingUploadCompleted;
        switch (self.scenario) {
            .success, .anonymous, .missing_guid, .numeric_checkout, .empty_checkout => {
                const url = switch (result) {
                    .checkout_url => |url| url,
                    else => return error.ManufacturingCheckoutUrlMissing,
                };
                const expected = switch (self.scenario) {
                    .numeric_checkout => "17",
                    .empty_checkout => "",
                    else => "https://checkout.invalid/local?label=λ",
                };
                if (!std.mem.eql(u8, url, expected) or self.stages != 2) return error.ManufacturingCheckoutUrlChanged;
            },
            else => {
                const failure = switch (result) {
                    .failed => |failure| failure,
                    else => return error.InvalidManufacturingUploadAccepted,
                };
                const stage: uploading.Stage = switch (self.scenario) {
                    .invalid_part, .missing_url, .part_error => .part_file,
                    .form_error => .form,
                    else => .checkout,
                };
                if (failure.stage != stage) return error.ManufacturingUploadFailureStageChanged;
                const code: anyerror = switch (self.scenario) {
                    .invalid_part, .missing_url => error.InvalidManufacturingPartFileReply,
                    .invalid_checkout, .missing_checkout => error.InvalidManufacturingCheckoutReply,
                    else => error.ManufacturingNetworkRequestFailed,
                };
                if (failure.reason.code != code) return error.ManufacturingUploadFailureCodeChanged;
                if (code == error.ManufacturingNetworkRequestFailed and (failure.reason.network_code == 0 or failure.reason.message.len == 0))
                    return error.ManufacturingUploadNetworkDiagnosticMissing;
            },
        }
    }
};

fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingManufacturingUploadArgument;
}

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
        .form = try argument(args, "--form"),
        .preview = try argument(args, "--preview"),
    };
    defer fixture.backend.deinit();
    defer fixture.context.delete();
    defer fixture.loop.delete();
    fixture.deadline = qt.QTimer.new2(fixture.context);
    fixture.deadline.setSingleShot(true);
    fixture.cancellation = qt.QTimer.new2(fixture.context);
    fixture.cancellation.setSingleShot(true);
    if (!relay.onSignal(fixture.deadline, "timeout()", fixture.context, &fixture, "manufacturing_upload_test", Fixture.deadlineReached) or
        !relay.onSignal(fixture.cancellation, "timeout()", fixture.context, &fixture, "manufacturing_upload_test", Fixture.cancel))
        return error.ManufacturingUploadFixtureConnectionFailed;
    for (std.enums.values(Scenario)) |scenario| try fixture.start(scenario);
    const value = try fixture.fields();
    defer value.delete();
    inline for (.{ false, true }) |missing_preview| {
        const attempt = uploading.Upload.start(fixture.backend, .{
            .fields = value,
            .form_path = if (missing_preview) fixture.form else "missing-manufacturing.form",
            .preview_path = if (missing_preview) "missing-manufacturing.png" else fixture.preview,
            .token = "",
            .completion = Fixture.complete,
            .context = &fixture,
        });
        if (attempt) |unexpected| {
            unexpected.deinit();
            return error.MissingManufacturingUploadFileAccepted;
        } else |failure| if (failure != (if (missing_preview) error.ManufacturingPreviewOpenFailed else error.ManufacturingFormOpenFailed)) return failure;
    }
}
