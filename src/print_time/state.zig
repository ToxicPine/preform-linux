//! Print-time state independent of Qt and native job execution.
const std = @import("std");

pub const State = struct {
    revision: u64 = 0,
    minutes: ?f64 = null,
    components: [3]?f64 = @splat(null),
    calculated: bool = false,

    pub fn invalidate(self: *State) void {
        self.* = .{ .revision = self.revision + 1 };
    }

    pub fn calculate(self: *State, minutes: f64) bool {
        if (wholeMinutes(minutes) == null) return false;
        self.revision += 1;
        self.minutes = minutes;
        self.calculated = true;
        return true;
    }

    pub fn breakdown(self: *State, components: [3]?f64) void {
        self.revision += 1;
        self.calculated = true;
        for (components, 0..) |minutes, index| {
            if (minutes) |value| {
                self.components[index] = if (wholeMinutes(value) != null) value else null;
            }
        }
    }

    pub fn estimate(self: *State, revision: u64, seconds: ?f64) bool {
        if (revision != self.revision) return false;
        if (seconds) |value| {
            const minutes = value / 60.0;
            self.minutes = if (wholeMinutes(minutes) != null) minutes else null;
        }
        return true;
    }
};

pub fn wholeMinutes(minutes: ?f64) ?u32 {
    const value = minutes orelse return null;
    if (!std.math.isFinite(value) or value < 0 or value > std.math.maxInt(u32)) return null;
    return @intFromFloat(value);
}

test "a late estimate cannot replace a newer full calculation" {
    var state: State = .{};
    const pending = state.revision;
    try std.testing.expect(state.calculate(7.5));
    try std.testing.expect(!state.estimate(pending, 3600));
    try std.testing.expect(state.calculated);
    try std.testing.expectEqual(@as(?f64, 7.5), state.minutes);
}

test "input changes discard calculations and obsolete estimates" {
    var state: State = .{};
    try std.testing.expect(state.calculate(125.9));
    state.breakdown(.{ 20, 65, 90 });
    const pending = state.revision;
    state.invalidate();
    try std.testing.expect(!state.estimate(pending, 3600));
    try std.testing.expect(!state.calculated);
    try std.testing.expectEqual(@as(?f64, null), state.minutes);
    try std.testing.expectEqual([3]?f64{ null, null, null }, state.components);
    try std.testing.expect(state.estimate(state.revision, 120));
    try std.testing.expectEqual(@as(?f64, 2), state.minutes);
    try std.testing.expect(!state.calculated);
}

test "invalid calculations preserve a valid result" {
    var state: State = .{};
    try std.testing.expect(state.calculate(60));
    for ([_]f64{ -1, std.math.nan(f64), std.math.inf(f64), 1e20 }) |value| {
        try std.testing.expect(!state.calculate(value));
        try std.testing.expectEqual(@as(?f64, 60), state.minutes);
    }
}
