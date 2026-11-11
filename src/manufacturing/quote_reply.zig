//! Desktop quote replies, retaining Qt's original numeric/string conversions.
const std = @import("std");
const qt = @import("libqt6zig");

pub const Quote = struct {
    price: f32,
    lead_time_days: i32,
    custom_text: []const u8,
};
pub const Rejection = struct {
    message: []const u8,
    material_unsupported: bool,
};
pub const Reply = union(enum) { quoted: Quote, rejected: Rejection };

/// Own all reply text independently of the network buffer and Qt temporaries.
pub const ParsedReply = struct {
    arena: std.heap.ArenaAllocator,
    value: Reply,

    pub fn parse(allocator: std.mem.Allocator, body: []const u8) !ParsedReply {
        const document = qt.QJsonDocument.fromJson(body);
        defer document.delete();
        if (document.isNull()) return error.EmptyManufacturingQuoteReply;
        const value = document.toVariant();
        defer value.delete();
        var fields = value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |field| field.delete();
            fields.deinit(allocator);
        }
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const text_allocator = arena.allocator();
        // Presence of lead_time_days selects the successful branch, even if
        // the response also contains error. Missing optional values use Qt's
        // default QVariant conversions, as in the pinned desktop parser.
        const empty = qt.QVariant.new();
        defer empty.delete();
        const reply: Reply = if (fields.get("lead_time_days")) |lead| .{ .quoted = .{
            .price = (fields.get("price") orelse empty).toFloat(),
            .lead_time_days = lead.toInt(),
            .custom_text = (fields.get("customQuoteText") orelse empty).toString(text_allocator),
        } } else if (fields.get("error")) |rejection| rejected: {
            const message = rejection.toString(text_allocator);
            break :rejected .{ .rejected = .{
                .message = message,
                .material_unsupported = std.mem.indexOf(u8, message, "is not available for quoting") != null,
            } };
        } else return error.InvalidManufacturingQuoteReply;
        return .{ .arena = arena, .value = reply };
    }

    pub fn deinit(self: *ParsedReply) void {
        self.arena.deinit();
    }
};
