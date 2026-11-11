//! Original FORM-collection request followed by a signed multipart POST.
const std = @import("std");
const qt = @import("libqt6zig");
const requests = @import("../http/request.zig");
const relay = @import("../qt/relay.zig");
extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;

pub const Failure = struct { code: anyerror, network_code: i32 = 0, message: []const u8 = "" };
pub const Uploaded = struct { uri: []const u8, key: []const u8 };
pub const Result = union(enum) { rejected: []const u8, uploaded: Uploaded, failed: Failure };
/// Result strings are borrowed during completion, which may destroy the upload.
pub const Completion = *const fn (*anyopaque, Result) void;
pub const Stage = enum { request, upload };
pub const Options = struct {
    form_path: []const u8,
    job_id: []const u8,
    material_code: []const u8,
    machine_type_id: []const u8,
    endpoint: ?[]const u8 = null,
    completion: Completion,
    context: *anyopaque,
};

pub const Upload = struct {
    allocator: std.mem.Allocator,
    network: qt.QNetworkAccessManager,
    context: qt.QObject,
    file: qt.QFile,
    file_owned: bool = true,
    reply: ?qt.QNetworkReply = null,
    stage: Stage = .request,
    completed: bool = false,
    uri: []const u8 = &.{},
    key: []const u8 = &.{},
    completion: Completion,
    data: *anyopaque,

    pub fn start(allocator: std.mem.Allocator, options: Options) !*Upload {
        const self = try allocator.create(Upload);
        self.* = .{
            .allocator = allocator,
            .network = qt.QNetworkAccessManager.new(),
            .context = qt.QObject.new(),
            .file = qt.QFile.new2(options.form_path),
            .completion = options.completion,
            .data = options.context,
        };
        errdefer self.deinit();
        if (!self.file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly))
            return error.CollectionFormOpenFailed;
        const override = getenv("PREFORM_ENV_COLLECTION_ENDPOINT");
        const endpoint = options.endpoint orelse if (override) |text| std.mem.span(text) else "https://data-collection.formlabs.com/production/v1/request-upload-formfile";
        const url = try httpUrl(allocator, endpoint);
        defer url.delete();
        const request = try requests.requestForUrl(allocator, url, "", "application/json");
        defer request.delete();
        const body = try std.json.Stringify.valueAlloc(allocator, .{
            .job_id = options.job_id,
            .materialCode = options.material_code,
            .size = self.file.size(),
            .machineTypeId = options.machine_type_id,
        }, .{});
        defer allocator.free(body);
        try self.watch(self.network.post2(request, body));
        return self;
    }

    /// Abort after disconnecting; cancellation never invokes completion.
    pub fn deinit(self: *Upload) void {
        self.stopReply();
        self.context.delete();
        if (self.file_owned) self.file.delete();
        // Completion may delete us while the reply is emitting finished().
        self.network.deleteLater();
        self.allocator.free(self.uri);
        self.allocator.free(self.key);
        self.allocator.destroy(self);
    }

    fn stopReply(self: *Upload) void {
        if (self.reply) |reply| {
            self.reply = null;
            _ = (qt.QObject{ .ptr = @ptrCast(reply.ptr) }).disconnect4(self.context);
            if (!reply.isFinished()) reply.abort();
            reply.deleteLater();
        }
    }

    fn watch(self: *Upload, reply: qt.QNetworkReply) !void {
        self.reply = reply;
        if (!relay.onSignal(reply, "finished()", self.context, self, "collection_upload", finished))
            return error.CollectionUploadConnectionFailed;
    }

    fn finished(self: *Upload) void {
        if (self.completed) return;
        const reply = self.reply.?;
        const network_code = reply.error0();
        if (network_code != qt.qnetworkreply_enums.NetworkError.NoError) {
            const allocator = self.allocator;
            const message = reply.errorString(allocator);
            defer allocator.free(message);
            self.complete(.{ .failed = .{ .code = error.CollectionNetworkRequestFailed, .network_code = network_code, .message = message } });
            return;
        }
        if (self.stage == .upload) {
            const allocator = self.allocator;
            const uri = self.uri;
            const key = self.key;
            self.uri = &.{};
            self.key = &.{};
            defer allocator.free(uri);
            defer allocator.free(key);
            self.complete(.{ .uploaded = .{ .uri = uri, .key = key } });
            return;
        }
        const allocator = self.allocator;
        const body = reply.readAll(allocator);
        defer allocator.free(body);
        self.acceptReply(body) catch |failure| {
            self.complete(.{ .failed = .{ .code = failure } });
        };
    }

    fn complete(self: *Upload, result: Result) void {
        self.completed = true;
        self.completion(self.data, result);
    }

    fn acceptReply(self: *Upload, body: []const u8) !void {
        const parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, body, .{});
        defer parsed.deinit();
        const object = try objectValue(parsed.value);
        const status = try stringField(object, "status");
        if (std.mem.eql(u8, status, "REJECTED")) {
            self.complete(.{ .rejected = try stringField(object, "reason") });
            return;
        }
        if (!std.mem.eql(u8, status, "ACCEPTED")) return error.InvalidCollectionStatus;
        const uri = try stringField(object, "s3_uri");
        const key = try stringField(object, "s3_key");
        const parameters = try objectValue(object.get("params") orelse return error.MissingCollectionParameters);
        const url = try httpUrl(self.allocator, try stringField(parameters, "url"));
        defer url.delete();
        const fields = try objectValue(parameters.get("fields") orelse return error.MissingCollectionFields);
        for (fields.values()) |value| if (value != .string) return error.InvalidCollectionField;
        self.uri = try self.allocator.dupe(u8, uri);
        self.key = try self.allocator.dupe(u8, key);
        const request = try requests.requestForUrl(self.allocator, url, "", null);
        defer request.delete();
        const multipart = qt.QHttpMultiPart.new2(qt.qhttpmultipart_enums.ContentType.FormDataType);
        var owned = true;
        errdefer if (owned) multipart.delete();
        for (fields.keys(), fields.values()) |name, value| {
            const part = qt.QHttpPart.new();
            defer part.delete();
            const text = try std.fmt.allocPrint(self.allocator, "form-data; name=\"{s}\"", .{name});
            defer self.allocator.free(text);
            const disposition = qt.QVariant.new24(text);
            defer disposition.delete();
            part.setHeader(qt.qnetworkrequest_enums.KnownHeaders.ContentDispositionHeader, disposition);
            part.setBody(value.string);
            multipart.append(part);
        }
        const file_part = qt.QHttpPart.new();
        defer file_part.delete();
        const disposition = qt.QVariant.new24("form-data; name=\"file\"");
        defer disposition.delete();
        file_part.setHeader(qt.qnetworkrequest_enums.KnownHeaders.ContentDispositionHeader, disposition);
        file_part.setBodyDevice(self.file);
        multipart.append(file_part);
        self.file.setParent(multipart);
        self.file_owned = false;
        self.stopReply();
        self.stage = .upload;
        const reply = self.network.post4(request, multipart);
        multipart.setParent(reply);
        owned = false;
        try self.watch(reply);
    }
};

fn objectValue(value: std.json.Value) !std.json.ObjectMap {
    return if (value == .object) value.object else error.ExpectedCollectionObject;
}

fn stringField(object: std.json.ObjectMap, name: []const u8) ![]const u8 {
    const value = object.get(name) orelse return error.MissingCollectionField;
    return if (value == .string) value.string else error.ExpectedCollectionString;
}

fn httpUrl(allocator: std.mem.Allocator, address: []const u8) !qt.QUrl {
    const url = qt.QUrl.new3(address);
    errdefer url.delete();
    const scheme = url.scheme(allocator);
    defer allocator.free(scheme);
    if (!url.isValid() or url.isRelative() or (!std.mem.eql(u8, scheme, "https") and !std.mem.eql(u8, scheme, "http")))
        return error.InvalidCollectionUrl;
    return url;
}
