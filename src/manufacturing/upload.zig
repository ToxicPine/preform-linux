//! Original three-stage manufacturing transport. All methods and callbacks run
//! on the backend's Qt thread. The caller retains the backend and prepared files.
const std = @import("std");
const qt = @import("libqt6zig");
const requests = @import("../http/request.zig");
const transport = @import("backend.zig");
const relay = @import("../qt/relay.zig");

pub const Stage = enum { part_file, form, checkout };
pub const Failure = struct { stage: Stage, reason: transport.Failure };
pub const Result = union(enum) { checkout_url: []const u8, failed: Failure };
/// Result text is borrowed during completion. Either callback may destroy the
/// upload. Stage notifications occur only after start() returns, on transitions.
pub const Completion = *const fn (*anyopaque, Result) void;
pub const StageChanged = *const fn (*anyopaque, Stage) void;
pub const Options = struct {
    fields: qt.QVariant,
    form_path: []const u8,
    preview_path: []const u8,
    token: []const u8,
    completion: Completion,
    stage_changed: ?StageChanged = null,
    context: *anyopaque,
};

pub const Upload = struct {
    backend: transport.Backend,
    context: qt.QObject,
    reply: ?qt.QNetworkReply = null,
    form: ?qt.QFile = null,
    token: []const u8 = &.{},
    part_id: []const u8 = &.{},
    stage: Stage = .part_file,
    completed: bool = false,
    completion: Completion,
    stage_changed: ?StageChanged,
    data: *anyopaque,

    pub fn start(backend: transport.Backend, options: Options) !*Upload {
        const self = try backend.allocator.create(Upload);
        self.* = .{
            .backend = backend,
            .context = qt.QObject.new(),
            .completion = options.completion,
            .stage_changed = options.stage_changed,
            .data = options.context,
        };
        errdefer self.deinit();
        self.token = try backend.allocator.dupe(u8, options.token);
        self.form = qt.QFile.new2(options.form_path);
        if (!self.form.?.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly))
            return error.ManufacturingFormOpenFailed;
        try self.beginPartFile(options.fields, options.preview_path);
        return self;
    }

    /// Cancellation is silent. Reply-owned files and multipart data remain
    /// alive until deferred reply deletion, including destruction in a callback.
    pub fn deinit(self: *Upload) void {
        self.stopReply();
        self.context.delete();
        if (self.form) |file| file.delete();
        const allocator = self.backend.allocator;
        allocator.free(self.token);
        allocator.free(self.part_id);
        allocator.destroy(self);
    }

    fn stopReply(self: *Upload) void {
        if (self.reply) |reply| {
            self.reply = null;
            _ = (qt.QObject{ .ptr = @ptrCast(reply.ptr) }).disconnect4(self.context);
            reply.abort();
            reply.deleteLater();
        }
    }

    fn watch(self: *Upload, reply: qt.QNetworkReply) !void {
        self.reply = reply;
        if (!relay.onSignal(reply, "finished()", self.context, self, "manufacturing_upload", finished))
            return error.ManufacturingUploadConnectionFailed;
    }

    fn beginPartFile(self: *Upload, value: qt.QVariant, preview_path: []const u8) !void {
        const allocator = self.backend.allocator;
        var fields = value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |field| field.delete();
            fields.deinit(allocator);
        }
        const multipart = qt.QHttpMultiPart.new2(qt.qhttpmultipart_enums.ContentType.FormDataType);
        var owned = true;
        errdefer if (owned) multipart.delete();
        inline for (.{ "file_name", "file_type", "machine_type_id", "volume_ml", "unsupported_volume_ml", "size_width_mm", "size_height_mm", "size_depth_mm", "model_data_blob" }) |name| {
            const field = fields.get(name) orelse return error.MissingManufacturingUploadField;
            const text = field.toString(allocator);
            defer allocator.free(text);
            const part = qt.QHttpPart.new();
            defer part.delete();
            const disposition = qt.QVariant.new24("form-data; name=\"" ++ name ++ "\"");
            defer disposition.delete();
            part.setHeader(qt.qnetworkrequest_enums.KnownHeaders.ContentDispositionHeader, disposition);
            part.setBody(text);
            multipart.append(part);
        }
        const preview = qt.QFile.new2(preview_path);
        preview.setParent(multipart);
        if (!preview.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly))
            return error.ManufacturingPreviewOpenFailed;
        const image = qt.QHttpPart.new();
        defer image.delete();
        const disposition = qt.QVariant.new24("form-data; name=\"thumbnail\"; filename=\"preview.png\"");
        defer disposition.delete();
        image.setHeader(qt.qnetworkrequest_enums.KnownHeaders.ContentDispositionHeader, disposition);
        const content_type = qt.QVariant.new24("image/png");
        defer content_type.delete();
        image.setHeader(qt.qnetworkrequest_enums.KnownHeaders.ContentTypeHeader, content_type);
        image.setBodyDevice(preview);
        multipart.append(image);
        const url = try self.backend.endpointUrl("/preform/part-files");
        defer url.delete();
        const request = try requests.requestForUrl(allocator, url, self.token, null);
        defer request.delete();
        const reply = self.backend.network.post4(request, multipart);
        multipart.setParent(reply);
        owned = false;
        try self.watch(reply);
    }

    fn beginForm(self: *Upload, address: []const u8) !void {
        const file = self.form orelse return error.ManufacturingFormBodyMissing;
        const url = qt.QUrl.new3(address);
        defer url.delete();
        // The presigned URL carries authorization. Never forward the account's
        // bearer token to its storage host.
        const request = try requests.requestForUrl(self.backend.allocator, url, "", "application/octet-stream");
        defer request.delete();
        const reply = self.backend.network.put(request, file);
        file.setParent(reply);
        self.form = null;
        self.stage = .form;
        try self.watch(reply);
        if (self.stage_changed) |changed| changed(self.data, .form);
    }

    fn beginCheckout(self: *Upload) !void {
        const allocator = self.backend.allocator;
        const body = try std.json.Stringify.valueAlloc(allocator, .{ .part_file_id = self.part_id }, .{});
        defer allocator.free(body);
        const url = try self.backend.endpointUrl("/preform/checkout");
        defer url.delete();
        const request = try requests.requestForUrl(allocator, url, self.token, "application/json");
        defer request.delete();
        self.stage = .checkout;
        try self.watch(self.backend.network.post2(request, body));
        if (self.stage_changed) |changed| changed(self.data, .checkout);
    }

    fn reject(self: *Upload, reason: transport.Failure) void {
        self.completed = true;
        self.stopReply();
        self.completion(self.data, .{ .failed = .{ .stage = self.stage, .reason = reason } });
    }

    fn finished(self: *Upload) void {
        if (self.completed) return;
        const reply = self.reply orelse return;
        self.reply = null;
        _ = (qt.QObject{ .ptr = @ptrCast(reply.ptr) }).disconnect4(self.context);
        defer reply.deleteLater();
        const allocator = self.backend.allocator;
        const network_code = reply.error0();
        if (network_code != qt.qnetworkreply_enums.NetworkError.NoError) {
            const message = reply.errorString(allocator);
            defer allocator.free(message);
            self.reject(.{ .code = error.ManufacturingNetworkRequestFailed, .network_code = network_code, .message = message });
            return;
        }
        if (self.stage == .form) {
            self.beginCheckout() catch |failure| self.reject(.{ .code = failure });
            return;
        }
        const body = reply.readAll(allocator);
        defer allocator.free(body);
        var parsed = ParsedLink.parse(allocator, body, self.stage) catch |failure| {
            self.reject(.{ .code = failure });
            return;
        };
        defer parsed.arena.deinit();
        if (self.stage == .part_file) {
            self.part_id = allocator.dupe(u8, parsed.guid) catch |failure| {
                self.reject(.{ .code = failure });
                return;
            };
            self.beginForm(parsed.url) catch |failure| self.reject(.{ .code = failure });
        } else {
            self.completed = true;
            self.completion(self.data, .{ .checkout_url = parsed.url });
        }
    }
};

const ParsedLink = struct {
    arena: std.heap.ArenaAllocator,
    url: []const u8,
    guid: []const u8,

    fn parse(allocator: std.mem.Allocator, body: []const u8, stage: Stage) !ParsedLink {
        const invalid = if (stage == .part_file) error.InvalidManufacturingPartFileReply else error.InvalidManufacturingCheckoutReply;
        const document = qt.QJsonDocument.fromJson(body);
        defer document.delete();
        if (document.isNull()) return invalid;
        const value = document.toVariant();
        defer value.delete();
        var fields = value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |field| field.delete();
            fields.deinit(allocator);
        }
        const url = fields.get(if (stage == .part_file) "url" else "checkout_url") orelse return invalid;
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const address = url.toString(arena.allocator());
        const guid = if (fields.get("guid")) |field| field.toString(arena.allocator()) else "";
        return .{
            .arena = arena,
            .url = address,
            .guid = guid,
        };
    }
};
