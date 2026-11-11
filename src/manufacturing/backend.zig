//! Qt transport for the original manufacturing backend. Requests stay on the
//! owning Qt thread; their caller owns cancellation and the captured scene.
const std = @import("std");
const qt = @import("libqt6zig");
const relay = @import("../qt/relay.zig");
const requests = @import("../http/request.zig");
const quotes = @import("quote_reply.zig");
extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;

pub const Failure = struct {
    code: anyerror,
    network_code: i32 = 0,
    /// Qt's translated network message, for the original user-facing error.
    message: []const u8 = "",
};
pub const QuoteResult = union(enum) { reply: quotes.Reply, failed: Failure };
/// Result text is borrowed for the duration of the callback. The callback may
/// destroy its QuoteRequest; no request state is accessed afterwards.
pub const QuoteCompletion = *const fn (*anyopaque, QuoteResult) void;

pub const Backend = struct {
    allocator: std.mem.Allocator,
    network: qt.QNetworkAccessManager,
    endpoint: []const u8,

    pub fn init(allocator: std.mem.Allocator) !Backend {
        const override = getenv("PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT");
        const endpoint = if (override) |text| std.mem.span(text) else "https://form-now-ecommerce-backend.formlabs.com";
        // The original caches the environment override and strips every final
        // slash. The desktop singleton owns this backend for its whole lifetime.
        const owned = try allocator.dupe(u8, std.mem.trimEnd(u8, endpoint, "/"));
        return .{ .allocator = allocator, .network = qt.QNetworkAccessManager.new(), .endpoint = owned };
    }

    /// All requests must be destroyed before the backend.
    pub fn deinit(self: Backend) void {
        self.network.delete();
        self.allocator.free(self.endpoint);
    }

    pub fn endpointUrl(self: Backend, route: []const u8) !qt.QUrl {
        const address = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ self.endpoint, route });
        defer self.allocator.free(address);
        return qt.QUrl.new3(address);
    }

    pub fn startQuote(self: Backend, description: qt.QVariant, token: []const u8, completion: QuoteCompletion, data: *anyopaque) !*QuoteRequest {
        const url = try self.endpointUrl("/preform/estimate-quote");
        defer url.delete();
        const request = try requests.requestForUrl(self.allocator, url, token, "application/json");
        defer request.delete();
        const document = qt.QJsonDocument.fromVariant(description);
        defer document.delete();
        if (document.isNull()) return error.InvalidManufacturingSceneDescription;
        const body = document.toJson(self.allocator);
        defer self.allocator.free(body);
        const pending = try self.allocator.create(QuoteRequest);
        errdefer self.allocator.destroy(pending);
        const context = qt.QObject.new();
        errdefer context.delete();
        const reply = self.network.post2(request, body);
        errdefer {
            reply.abort();
            reply.deleteLater();
        }
        pending.* = .{ .allocator = self.allocator, .context = context, .reply = reply, .completion = completion, .data = data };
        if (!relay.onSignal(reply, "finished()", context, pending, "manufacturing_quote", QuoteRequest.finished))
            return error.ManufacturingQuoteConnectionFailed;
        return pending;
    }
};

pub const QuoteRequest = struct {
    allocator: std.mem.Allocator,
    context: qt.QObject,
    reply: qt.QNetworkReply,
    completion: QuoteCompletion,
    data: *anyopaque,
    completed: bool = false,

    /// Disconnect before aborting: a canceled or superseded quote never reports
    /// a late result. Deferred reply deletion is safe inside its finished signal.
    pub fn deinit(self: *QuoteRequest) void {
        self.context.delete();
        if (!self.completed) self.reply.abort();
        self.reply.deleteLater();
        self.allocator.destroy(self);
    }

    fn finished(self: *QuoteRequest) void {
        if (self.completed) return;
        self.completed = true;
        const allocator = self.allocator;
        const network_code = self.reply.error0();
        if (network_code != qt.qnetworkreply_enums.NetworkError.NoError) {
            const message = self.reply.errorString(allocator);
            defer allocator.free(message);
            self.completion(self.data, .{ .failed = .{ .code = error.ManufacturingNetworkRequestFailed, .network_code = network_code, .message = message } });
            return;
        }
        const body = self.reply.readAll(allocator);
        defer allocator.free(body);
        var parsed = quotes.ParsedReply.parse(allocator, body) catch |failure| {
            self.completion(self.data, .{ .failed = .{ .code = failure } });
            return;
        };
        defer parsed.deinit();
        self.completion(self.data, .{ .reply = parsed.value });
    }
};
