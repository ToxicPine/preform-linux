const std = @import("std");
const behavior = @import("import_behavior");

const Expected = struct {
    metadata: bool,
    repair: behavior.RepairDecision,
    errors: behavior.DiagnosticDecision,
    warnings: behavior.DiagnosticDecision,
    skip_size_prompts: bool,
};
const Case = struct { flags: behavior.ImportBehavior, expected: Expected };
var mode_index: usize = 0;
var modifiers: u3 = 0;

pub fn main(init: std.process.Init) void {
    verify(init.gpa) catch |failure| {
        std.debug.print("{{\"event\":\"test_failure\",\"case\":\"import_behavior\",\"code\":\"{s}\",\"mode\":{d},\"modifiers\":{d}}}\n", .{ @errorName(failure), mode_index, modifiers });
        std.process.exit(1);
    };
}

fn verify(allocator: std.mem.Allocator) !void {
    const oracle = try std.json.parseFromSlice([]const Case, allocator, @embedFile("expected.json"), .{});
    defer oracle.deinit();
    if (oracle.value.len != 16) return error.IncompleteModeReference;
    for (oracle.value, 0..) |entry, index| {
        mode_index = index;
        for (0..4) |mask| {
            modifiers = @intCast(mask);
            var flags = entry.flags;
            flags.grouping = mask & 1 != 0;
            flags.force_split = mask & 2 != 0;
            if (flags.needsMetadata(true) != entry.expected.metadata) return error.MetadataDecisionMismatch;
            if (flags.needsMetadata(false)) return error.UnexpectedMeshMetadata;
            if (flags.repairDecision() != entry.expected.repair) return error.RepairDecisionMismatch;
            if (flags.diagnosticDecision() != entry.expected.errors) return error.ErrorDecisionMismatch;
            if (flags.diagnosticDecision() != entry.expected.warnings) return error.WarningDecisionMismatch;
            if (flags.skipSizePrompts() != entry.expected.skip_size_prompts) return error.SizePromptDecisionMismatch;
        }
    }
}
