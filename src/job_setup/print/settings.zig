//! Native profile snapshots and presentation for the upstream print-setting grid.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const profiles = @import("../../print_settings/resolver.zig");
const cards = @import("../card.zig");
const selections = @import("../selection.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
extern fn preform_print_setting_card_details(usize, *const anyopaque, *const anyopaque, *anyopaque) callconv(.c) bool;

/// Description visibility is a step-level policy supplied by the controller.
/// A supplied selection retains its full value, even when no card equals it.
pub fn create(parent: qt.QObject, identifier: qt.QVariant, incoming: ?*anyopaque, show_descriptions: bool) !*selections.Selection {
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const catalog = try profiles.sortedProfileIds(identifier, diagnostic);
    defer catalog.delete();
    const message = diagnostic.toString(allocator);
    defer allocator.free(message);
    if (message.len != 0) return error.InvalidMaterialIdentifier;
    const entries = catalog.toList(allocator);
    defer allocator.free(entries);
    defer for (entries) |entry| entry.delete();
    const model = try selections.create(parent);
    errdefer model.object.delete();
    for (entries) |id| {
        const text = qt.QVariant.new3(id);
        defer text.delete();
        if (!text.convert2(Type.QString)) return error.InvalidPrintSettingUuid;
        const profile = try profiles.findProfile(text);
        const card = cards.createProfile(model.object, profile) catch |failure| {
            profile.delete();
            return failure;
        };
        try populate(card, profile, show_descriptions);
        try model.add(card);
    }
    if (incoming) |source| {
        const pointer = try profiles.cloneProfile(source, diagnostic) orelse return error.ExpectedNativePrintSetting;
        const retained = qt.QObject{ .ptr = @ptrCast(pointer) };
        retained.setParent(model.object);
        model.selected = .{ .profile = retained };
    } else if (model.cards.items.len != 0) {
        model.selected = model.cards.items[0].choice;
    }
    return model;
}

fn populate(card: *cards.Card, profile: qt.QObject, show_descriptions: bool) !void {
    const library = try native_context.library();
    const source = try native_context.printSettingRegistry();
    const map_type = qt.QMetaType.new4(Type.QVariantMap);
    defer map_type.delete();
    const details = qt.QVariant.new2(map_type);
    defer details.delete();
    if (!preform_print_setting_card_details(library.base, @ptrCast(source.ptr), @ptrCast(profile.ptr), details.data().?))
        return error.NativePrintSettingCardDetailsFailed;
    var fields = details.toMap(allocator);
    defer {
        for (fields.keys()) |key| allocator.free(key);
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    inline for (.{ .{ "cardTags", cards.Field.tags }, .{ "bottomRightCornerLabel", cards.Field.corner_label } }) |field|
        try card.set(field[1], fields.get(field[0]) orelse return error.NativePrintSettingCardDetailsFailed);
    const title = profile.property("name");
    defer title.delete();
    try card.set(.title, title);
    if (show_descriptions) {
        const description = profile.property("description");
        defer description.delete();
        try card.set(.description, description);
    }
    const version = profile.property("versionString");
    defer version.delete();
    try card.set(.sub_info, version);
    const origin = profile.property("source");
    defer origin.delete();
    if (origin.toInt() == 0) {
        try card.text(.badge_icon, "qrc:/lib/UI/icons/JobSetup/FormlabsPrintSetting.svg");
    } else {
        const color_text = profile.property("materialIconColor");
        defer color_text.delete();
        const text = color_text.toString(allocator);
        defer allocator.free(text);
        const color = qt.QColor.fromString(text);
        defer color.delete();
        const value = qml.variant(Type.QColor, @ptrCast(color.ptr));
        defer value.delete();
        try card.set(.color, value);
    }
    const open = profile.property("isOpenMaterial");
    defer open.delete();
    if (!open.toBool()) return;
    // Subtitle uses the base material, not the custom company's editable name.
    const base_value = profile.property("baseMaterial");
    defer base_value.delete();
    const base_pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(base_value.constData() orelse return error.NativeBaseMaterialUnavailable))).* orelse return error.NativeBaseMaterialUnavailable;
    const base = qt.QObject{ .ptr = @ptrCast(base_pointer) };
    const scene = base.property("material_Scene");
    defer scene.delete();
    const code = try qml.pointerGadgetProperty(scene, "identifier_materialCode");
    defer code.delete();
    const code_text = code.toString(allocator);
    defer allocator.free(code_text);
    const excluded = (fields.get("openMaterialCode") orelse return error.NativePrintSettingCardDetailsFailed).toString(allocator);
    defer allocator.free(excluded);
    if (std.mem.eql(u8, code_text, excluded)) return;
    const subtitle = try qml.pointerGadgetProperty(scene, "identifier_materialName");
    defer subtitle.delete();
    try card.set(.sub_title, subtitle);
    // The desktop truncates the validated ASCII base-material code to six
    // characters. An open profile's own materialCode instead names FLOPEN.
    const material_code = code_text[0..@min(6, code_text.len)];
    const resource = try std.fmt.allocPrint(allocator, ":/lib/UI/icons/resin_droplets/{s}.svg", .{material_code});
    defer allocator.free(resource);
    if (qt.QFile.exists2(resource)) {
        const url = try std.mem.concat(allocator, u8, &.{ "qrc", resource });
        defer allocator.free(url);
        try card.text(.sub_title_icon, url);
    } else try card.text(.sub_title_icon, "qrc:/lib/UI/icons/resin_droplets/Unknown.svg");
}

/// A caller receives a fresh wrapper, so editing it cannot mutate a card's value.
pub fn snapshot(model: *selections.Selection) !?*anyopaque {
    const selected = model.selected orelse return null;
    if (selected != .profile) return error.ExpectedPrintSettingSelection;
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    return try profiles.cloneProfile(@ptrCast(selected.profile.ptr), diagnostic) orelse error.NativePrintSettingSnapshotFailed;
}
