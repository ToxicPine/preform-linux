//! Desktop FORM positioning preferences, using upstream keys and feature policy.
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native = @import("../native/abi.zig");
const native_context = @import("../native/context.zig");

/// A pristine project uses the incoming workspace; appended imports use the
/// workspace stored in UiPreferencesRegistry, matching the desktop controller.
pub fn allowModelsOutsideBuild(incoming_workspace: ?i32) !bool {
    const settings = qt.QSettings.new14(qt.QObject{ .ptr = null });
    defer settings.delete();
    settings.beginGroup("UiPreferencesRegistry");
    const workspace = incoming_workspace orelse current: {
        const fallback = qt.QVariant.new4(@intFromEnum(native.Workspace.default));
        defer fallback.delete();
        const value = settings.value("workspace", fallback);
        defer value.delete();
        break :current value.toInt();
    };
    // The desktop defaults Dental to false; other workspaces use the native
    // feature flag. An explicitly saved preference overrides either default.
    const default = workspace != @intFromEnum(native.Workspace.dental) and try defaultAllowsOutside();
    const fallback = qt.QVariant.new8(default);
    defer fallback.delete();
    const value = settings.value("allowModelsOutsideBuild", fallback);
    defer value.delete();
    return value.toBool();
}

fn defaultAllowsOutside() !bool {
    const name = qt.QVariant.new24("preform-flag-allowModelsOutsideBuildDefault");
    defer name.delete();
    const value = try qml.invoke(try native_context.featureFlags(), "qml_enabled(QString)", &.{name});
    defer value.delete();
    if (value.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidNativeImportPositioningDefault;
    return value.toBool();
}
