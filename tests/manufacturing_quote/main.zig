const std = @import("std");
const qt = @import("libqt6zig");
const quotes = @import("manufacturing/quote_reply.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_quote\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    const fixtures = .{
        .{ "{\"price\":123.75,\"lead_time_days\":5,\"customQuoteText\":\"Special λ\"}", @as(f32, 123.75), @as(i32, 5), "Special λ" },
        .{ "{\"price\":\"12.5\",\"lead_time_days\":\"7\"}", @as(f32, 12.5), @as(i32, 7), "" },
        .{ "{\"lead_time_days\":0}", @as(f32, 0), @as(i32, 0), "" },
        .{ "{\"lead_time_days\":3,\"error\":\"ignored when quote is present\"}", @as(f32, 0), @as(i32, 3), "" },
    };
    inline for (fixtures) |fixture| {
        var parsed = try quotes.ParsedReply.parse(init.gpa, fixture[0]);
        defer parsed.deinit();
        const quote = switch (parsed.value) {
            .quoted => |value| value,
            .rejected => return error.ValidManufacturingQuoteRejected,
        };
        if (quote.price != fixture[1] or quote.lead_time_days != fixture[2] or
            !std.mem.eql(u8, quote.custom_text, fixture[3]))
            return error.ManufacturingQuoteValuesChanged;
    }
    inline for (.{
        .{ "{\"error\":\"Resin is not available for quoting: λ\"}", "Resin is not available for quoting: λ", true },
        .{ "{\"error\":\"Resin IS NOT AVAILABLE FOR QUOTING\"}", "Resin IS NOT AVAILABLE FOR QUOTING", false },
        .{ "{\"error\":\"Retry later\"}", "Retry later", false },
    }) |fixture| {
        var parsed = try quotes.ParsedReply.parse(init.gpa, fixture[0]);
        defer parsed.deinit();
        const rejection = switch (parsed.value) {
            .rejected => |value| value,
            .quoted => return error.RejectedManufacturingQuoteAccepted,
        };
        if (!std.mem.eql(u8, rejection.message, fixture[1]) or rejection.material_unsupported != fixture[2])
            return error.ManufacturingQuoteRejectionChanged;
    }
    inline for (.{ "", "not json", "null" }) |body|
        try rejectedBody(init.gpa, body, error.EmptyManufacturingQuoteReply);
    inline for (.{ "{}", "[]", "{\"price\":12}" }) |body|
        try rejectedBody(init.gpa, body, error.InvalidManufacturingQuoteReply);
    const source = try init.gpa.dupe(u8, "{\"price\":3,\"lead_time_days\":1,\"customQuoteText\":\"retained\"}");
    var independent = try quotes.ParsedReply.parse(init.gpa, source);
    defer independent.deinit();
    @memset(source, 0);
    init.gpa.free(source);
    if (!std.mem.eql(u8, independent.value.quoted.custom_text, "retained"))
        return error.ManufacturingQuoteTextBorrowsInput;
}

fn rejectedBody(allocator: std.mem.Allocator, body: []const u8, expected: anyerror) !void {
    if (quotes.ParsedReply.parse(allocator, body)) |value| {
        var parsed = value;
        parsed.deinit();
        return error.InvalidManufacturingQuoteAccepted;
    } else |failure| if (failure != expected) return failure;
}
