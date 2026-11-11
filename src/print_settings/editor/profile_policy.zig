//! SDK-owned machine presentation and editor material availability.
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
extern fn preform_editor_profile_available(usize, qt.QObject, qt.QObject, qt.QVariant, *bool) callconv(.c) c_int;
extern fn preform_editor_open_material_code(usize, qt.QVariant) callconv(.c) c_int;

pub fn machine(plugin: qt.QObject, profile: qt.QObject) !qt.QVariant {
    const identity = profile.property("machineTypeIdAndCapabilities");
    defer identity.delete();
    return qml.invoke(plugin, "qml_createMachineTypeModel(PreForm::MachineType::IdAndCapabilities)", &.{identity});
}
pub fn product(plugin: qt.QObject, model: qt.QVariant) !qt.QVariant {
    return qml.invoke(plugin, "qml_getProductName(PreForm::MachineTypeModel)", &.{model});
}
pub fn available(plugin: qt.QObject, profile: qt.QObject, model: qt.QVariant, canonical: *bool) !bool {
    const status = preform_editor_profile_available((try native_context.library()).base, plugin, profile, model, canonical);
    if (status < 0) return error.NativeEditorMaterialAvailabilityFailed;
    return status == 1;
}
pub fn openMaterialCode() !qt.QVariant {
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_editor_open_material_code((try native_context.library()).base, result) != 1) return error.NativeEditorOpenMaterialCodeUnavailable;
    return result;
}
