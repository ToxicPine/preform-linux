//! Original queued-model gadget values, with Qt-owned copy-on-write sequences.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;
extern fn preform_preset_model_types() callconv(.c) c_int;
extern fn preform_preset_model_list(qt.QVariant, qt.QVariant) callconv(.c) c_int;

pub const name = "PreForm::UI::PresetModelData";
pub const list_name = "QList<" ++ name ++ ">";

pub fn register() !void {
    if (preform_preset_model_types() != 1) return error.PresetModelRegistrationFailed;
}

pub fn create() !qt.QVariant {
    try register();
    const meta = qt.QMetaType.fromName(name);
    defer meta.delete();
    return qt.QVariant.new2(meta);
}

pub fn queued(url: qt.QUrl) !qt.QVariant {
    const result = try create();
    errdefer result.delete();
    const path = qt.QVariant.new26(url);
    defer path.delete();
    try write(result, "path", path);
    // The desktop derives the caption from QFileInfo(url.toString()), retaining
    // inner suffixes (arch.scan.stl -> arch.scan) and Qt's URL display rules.
    const text = url.toString(allocator);
    defer allocator.free(text);
    const info = qt.QFileInfo.new2(text);
    defer info.delete();
    const caption = info.completeBaseName(allocator);
    defer allocator.free(caption);
    const title = qt.QVariant.new24(caption);
    defer title.delete();
    try write(result, "displayName", title);
    return result;
}

pub fn read(value: qt.QVariant, field_name: [:0]const u8) !qt.QVariant {
    const field = try property(value, field_name);
    defer field.delete();
    return field.readOnGadget(value.constData());
}

pub fn write(value: qt.QVariant, field_name: [:0]const u8, field_value: qt.QVariant) !void {
    const field = try property(value, field_name);
    defer field.delete();
    // data() detaches shared storage before mutating a gadget snapshot.
    if (!field.writeOnGadget(value.data(), field_value)) return error.PresetModelWriteFailed;
}

fn property(value: qt.QVariant, field_name: [:0]const u8) !qt.QMetaProperty {
    const meta = value.metaType();
    defer meta.delete();
    const expected = qt.QMetaType.fromName(name);
    defer expected.delete();
    if (value.typeId() != expected.id()) return error.ExpectedPresetModelData;
    const object = meta.metaObject();
    const index = object.indexOfProperty(field_name);
    if (index < 0) return error.UnknownPresetModelField;
    return object.property(index);
}

pub fn list(values: []const qt.QVariant) !qt.QVariant {
    try register();
    const input = qt.QVariant.new20(@constCast(values));
    defer input.delete();
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_preset_model_list(input, result) != 1) return error.ExpectedPresetModelSequence;
    return result;
}
