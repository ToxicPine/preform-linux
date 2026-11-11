//! Recoverable upstream page data; translate once when each tour is constructed.
const std = @import("std");
const qt = @import("libqt6zig");
const step = @import("step.zig");
const allocator = std.heap.c_allocator;
const context = "PreForm::UI::Onboarding::OnboardingController";
const Page = struct {
    title: []const u8,
    text: []const u8,
    imageUrl: []const u8,
    videoUrl: []const u8,
    vAlign: i32,
    arrowDirection: i32,
    targetItemName: []const u8,
    targetHighlight: i32,
    targetPopupDistance: f32,
};

pub fn load() ![]step.Values {
    const file = qt.QFile.new2(":/metadata/onboarding.json");
    defer file.delete();
    if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly)) return error.OnboardingPagesUnavailable;
    const bytes = file.readAll(allocator);
    defer allocator.free(bytes);
    if (file.error0() != qt.qfiledevice_enums.FileError.NoError) return error.OnboardingPagesReadFailed;
    const parsed = try std.json.parseFromSlice([]Page, allocator, bytes, .{});
    defer parsed.deinit();
    if (parsed.value.len == 0) return error.EmptyOnboardingTour;
    const result = try allocator.alloc(step.Values, parsed.value.len);
    var completed: usize = 0;
    errdefer {
        release(result[0..completed]);
        allocator.free(result);
    }
    for (parsed.value, result) |page, *values| {
        for (values) |*value| value.* = qt.QVariant.new();
        completed += 1;
        inline for (std.enums.values(step.Field), 0..) |field, index| {
            const value = switch (field) {
                .title, .text => try translated(@field(page, @tagName(field))),
                .imageUrl, .videoUrl => url(@field(page, @tagName(field))),
                .vAlign => qt.QVariant.new4(page.vAlign),
                .arrowDirection => step.enumValue(.arrowDirection, page.arrowDirection),
                .targetHighlight => step.enumValue(.targetHighlight, page.targetHighlight),
                .targetPopupDistance => qt.QVariant.new10(page.targetPopupDistance),
                .targetItemName => qt.QVariant.new24(page.targetItemName),
            };
            values[index].delete();
            values[index] = value;
        }
    }
    return result;
}

fn release(pages: []step.Values) void {
    for (pages) |values| for (values) |value| value.delete();
}

pub fn destroy(pages: []step.Values) void {
    release(pages);
    allocator.free(pages);
}

fn translated(text: []const u8) !qt.QVariant {
    const source = try allocator.dupeZ(u8, text);
    defer allocator.free(source);
    const caption = qt.QCoreApplication.translate(allocator, context, source);
    defer allocator.free(caption);
    return qt.QVariant.new24(caption);
}
fn url(text: []const u8) qt.QVariant {
    const value = qt.QUrl.new3(text);
    defer value.delete();
    return qt.QVariant.new26(value);
}
