const std = @import("std");
const qt = @import("libqt6zig");

/// Shared TLS/header policy for desktop HTTP requests.
/// A presigned URL uses an empty token; its authorization is in the URL itself.
pub fn requestForUrl(allocator: std.mem.Allocator, url: qt.QUrl, token: []const u8, content_type: ?[]const u8) !qt.QNetworkRequest {
    const request = qt.QNetworkRequest.new2(url);
    errdefer request.delete();
    if (content_type) |value| request.setRawHeader("Content-Type", value);
    if (token.len != 0) {
        const bearer = try std.fmt.allocPrint(allocator, "Bearer {s}", .{token});
        defer allocator.free(bearer);
        request.setRawHeader("Authorization", bearer);
    }
    const tls = qt.QSslConfiguration.defaultConfiguration();
    defer tls.delete();
    tls.setProtocol(qt.qssl_enums.SslProtocol.SecureProtocols);
    request.setSslConfiguration(tls);
    return request;
}
