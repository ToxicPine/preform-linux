//! Consent policy recovered from the pinned public desktop release.
const std = @import("std");

pub const analytics_default = true;
pub const models_default = false;
pub const collection_forced = false;

pub const Status = enum { unknown, accepted, refused };

// Versions are borrowed; the settings owner keeps their storage alive.
pub const Record = struct {
    status: Status = .unknown,
    previous: Status = .unknown,
    version: []const u8 = "",

    pub fn needsAnswer(self: Record, current_version: []const u8) bool {
        return switch (self.status) {
            .unknown => true,
            .accepted => false,
            .refused => !std.mem.eql(u8, self.version, current_version),
        };
    }

    pub fn update(self: *Record, allowed: bool, current_version: []const u8) bool {
        const status: Status = if (allowed) .accepted else .refused;
        if (self.status == status and std.mem.eql(u8, self.version, current_version)) return false;
        const previous = self.status;
        self.* = .{ .status = status, .previous = previous, .version = current_version };
        return true;
    }
};

pub const State = struct {
    analytics: Record = .{},
    diagnostics: Record = .{},
    models: Record = .{},

    pub fn dataCollectionAllowed(self: State) bool {
        return self.analytics.status == .accepted and self.diagnostics.status == .accepted;
    }

    pub fn modelLoggingAllowed(self: State) bool {
        return self.models.status == .accepted;
    }

    pub fn answered(self: State) bool {
        return self.analytics.status != .unknown and self.diagnostics.status != .unknown and self.models.status != .unknown;
    }

    pub fn userAnswerNeeded(self: State, current_version: []const u8) bool {
        // Upstream asks again about refused device-data consent after a version
        // change. Model-data refusals remain valid across versions.
        return self.analytics.needsAnswer(current_version) or
            self.diagnostics.needsAnswer(current_version) or self.models.status == .unknown;
    }

    pub fn setUserAnswer(self: *State, device_data: bool, model_data: bool, current_version: []const u8) bool {
        return self.updateUserAnswer(device_data, device_data, model_data, current_version);
    }

    pub fn updateUserAnswer(self: *State, analytics: bool, diagnostics: bool, models: bool, current_version: []const u8) bool {
        // Evaluate every update even when an earlier record changed.
        const analytics_changed = self.analytics.update(analytics, current_version);
        const diagnostics_changed = self.diagnostics.update(diagnostics, current_version);
        const models_changed = self.models.update(models, current_version);
        return analytics_changed or diagnostics_changed or models_changed;
    }
};

test "an unanswered dialog uses defaults without granting collection" {
    const state: State = .{};
    try std.testing.expect(analytics_default and !models_default and !collection_forced);
    try std.testing.expect(!state.dataCollectionAllowed());
    try std.testing.expect(!state.modelLoggingAllowed());
    try std.testing.expect(!state.answered());
    try std.testing.expect(state.userAnswerNeeded("3.64.2"));
}

test "analytics requires both device-data answers; models remain independent" {
    var state: State = .{};
    try std.testing.expect(state.updateUserAnswer(true, false, true, "3.64.2"));
    try std.testing.expect(!state.dataCollectionAllowed());
    try std.testing.expect(state.modelLoggingAllowed());
    try std.testing.expect(state.answered());
    try std.testing.expect(!state.userAnswerNeeded("3.64.2"));
    try std.testing.expect(state.userAnswerNeeded("3.64.3"));
    try std.testing.expect(state.updateUserAnswer(false, true, false, "3.64.2"));
    try std.testing.expect(!state.dataCollectionAllowed());
    try std.testing.expect(!state.modelLoggingAllowed());
}

test "device-data refusal is renewed for each exact version" {
    var state: State = .{};
    try std.testing.expect(state.setUserAnswer(false, true, "3.64.2"));
    try std.testing.expect(!state.userAnswerNeeded("3.64.2"));
    try std.testing.expect(state.userAnswerNeeded("3.64.2.665"));
    try std.testing.expect(state.userAnswerNeeded("3.64.3"));
    try std.testing.expect(state.setUserAnswer(false, true, "3.64.3"));
    try std.testing.expectEqual(Status.refused, state.analytics.previous);
    try std.testing.expectEqualStrings("3.64.3", state.diagnostics.version);
    try std.testing.expect(!state.userAnswerNeeded("3.64.3"));
}

test "accepted device-data consent and refused model consent survive upgrades" {
    var state: State = .{};
    try std.testing.expect(state.setUserAnswer(true, false, "3.64.2"));
    try std.testing.expect(state.dataCollectionAllowed());
    try std.testing.expect(!state.modelLoggingAllowed());
    try std.testing.expect(!state.userAnswerNeeded("4.0.0"));
    state.models = .{};
    try std.testing.expect(!state.answered());
    try std.testing.expect(state.userAnswerNeeded("3.64.2"));
}

test "answer updates preserve history and suppress unchanged notifications" {
    var state: State = .{};
    try std.testing.expect(state.setUserAnswer(false, false, "3.64.2"));
    try std.testing.expectEqual(Status.unknown, state.analytics.previous);
    try std.testing.expect(!state.setUserAnswer(false, false, "3.64.2"));
    try std.testing.expect(state.setUserAnswer(true, true, "3.64.2"));
    try std.testing.expectEqual(Status.refused, state.analytics.previous);
    try std.testing.expectEqual(Status.refused, state.diagnostics.previous);
    try std.testing.expectEqual(Status.refused, state.models.previous);
    try std.testing.expect(!state.setUserAnswer(true, true, "3.64.2"));
    try std.testing.expect(state.setUserAnswer(true, true, "3.64.3"));
    try std.testing.expectEqual(Status.accepted, state.analytics.previous);
    try std.testing.expectEqualStrings("3.64.3", state.models.version);
}
