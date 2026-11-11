//! Original option-card presentation and native print-profile application.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const profiles = @import("../../print_settings/resolver.zig");
const registry = @import("server_registry");
const cards = @import("../card.zig");
const selections = @import("../selection.zig");
const allocator = std.heap.c_allocator;
pub const Kind = enum { job_label, bp2, timelapse };
extern fn preform_apply_print_options(usize, *anyopaque, bool, ?*const bool, *anyopaque) callconv(.c) c_int;
extern fn preform_apply_bp2(usize, *anyopaque, usize, *anyopaque) callconv(.c) c_int;
extern fn preform_printer_capabilities(usize, *const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;

/// Printer-type policy only. The controller must additionally apply device
/// camera restrictions and the step's material-specific job-label exclusions.
pub fn printerCapabilities(machine: qt.QVariant) !qt.QVariant {
    const library = try native_context.library();
    const map_type = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
    defer map_type.delete();
    const result = qt.QVariant.new2(map_type);
    errdefer result.delete();
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    switch (preform_printer_capabilities(library.base, @ptrCast(machine.ptr), result.data().?, diagnostic.data().?)) {
        1 => return result,
        0 => return error.ExpectedNativePrinterTypeModel,
        else => return error.NativePrinterCapabilitiesFailed,
    }
}

pub fn seamline(parent: qt.QObject, incoming: cards.Seamline) !*selections.Selection {
    const model = try selections.create(parent);
    errdefer model.object.delete();
    inline for (.{
        .{ cards.Seamline.minimize, "Minimize", "Only models larger than one LPU region will have a seamline artifact along the centerline.", "qrc:/lib/UI/icons/JobSetup/MinimizeSeamline.svg" },
        .{ cards.Seamline.center, "Center", "Models crossing the centerline will have a seamline artifact. Prints slightly faster than Minimize mode.", "qrc:/lib/UI/icons/JobSetup/StandardSeamline.svg" },
    }) |entry| {
        const card = try cards.createPresentation(model.object);
        card.choice = .{ .seamline = entry[0] };
        // The desktop uses QObject::tr for these particular labels.
        try translated(card, .title, "QObject", entry[1]);
        try translated(card, .description, "QObject", entry[2]);
        try card.text(.icon, entry[3]);
        try model.add(card);
    }
    model.selected = .{ .seamline = incoming };
    return model;
}

pub fn optionCard(parent: qt.QObject, kind: Kind) !*cards.Card {
    const card = try cards.createPresentation(parent);
    errdefer card.object.delete();
    switch (kind) {
        .job_label => {
            try translated(card, .title, context, "Print Job Label");
            try translated(card, .description, context, "Prints a plaque with your job name at the top of the build volume.");
            try card.text(.icon, "qrc:/lib/UI/icons/JobSetup/JobLabel.png");
        },
        .bp2 => {
            try translated(card, .title, context, "Optimized Settings for Build Platform 2 and Form Auto");
            try translated(card, .description, context, "Optimize auto support and layout features to improve part releases with Build Platform 2 and Form Auto.");
        },
        .timelapse => {
            try translated(card, .title, context, "Timelapse Recording");
            try translated(card, .description, context, "Create a Timelapse of your print in action. Enabling this feature may lead to increased print time and a higher risk of failure. Download the finished timelapse from your Formlabs Dashboard. Make sure your printer is connected to your Formlabs account and the camera is enabled.");
            try card.text(.badge_icon, "qrc:/icons/print-settings-editor/experimental-tag");
        },
    }
    return card;
}
const context = "PreForm::UI::JobSetup::PrintSettingsStep";
fn translated(card: *cards.Card, field: cards.Field, translation_context: [:0]const u8, text: [:0]const u8) !void {
    const value = qt.QCoreApplication.translate(allocator, translation_context, text);
    defer allocator.free(value);
    try card.text(field, value);
}

pub fn selected(model: *selections.Selection) !cards.Seamline {
    const choice = model.selected orelse return error.ExpectedSeamlineSelection;
    if (choice != .seamline) return error.ExpectedSeamlineSelection;
    return choice.seamline;
}

/// Keep the original wrapper unchanged. A null timelapse means unsupported and
/// leaves that knob untouched; the desktop always applies the seamline choice.
/// BP2 replaces the copied base material and resets its public fields through
/// the native SDK, matching the desktop controller's update sequence.
pub fn apply(source: ?*anyopaque, mode: cards.Seamline, timelapse: ?bool, bp2: bool) !*anyopaque {
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const pointer = try profiles.cloneProfile(source, diagnostic) orelse return error.ExpectedNativePrintSetting;
    const object = qt.QObject{ .ptr = @ptrCast(pointer) };
    errdefer object.delete();
    const library = try native_context.library();
    if (preform_apply_print_options(library.base, pointer, mode == .minimize, if (timelapse) |*enabled| enabled else null, diagnostic.data().?) != 1)
        return error.NativePrintOptionsUpdateFailed;
    if (bp2) {
        if (preform_apply_bp2(library.base, pointer, registry.objects.material_provider.size, diagnostic.data().?) != 1)
            return error.NativeBp2UpdateFailed;
    }
    return pointer;
}
