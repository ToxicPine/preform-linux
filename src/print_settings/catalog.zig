//! Compatible print-setting choices from the actual SDK registry.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native = @import("../native/abi.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
extern fn preform_print_setting_ids(usize, *const anyopaque, *anyopaque) callconv(.c) bool;

/// Material, thickness and setting cards share this source. Preserve native
/// compatibility decisions and UUIDs; returned maps own all of their values.
/// Presentation grouping/ordering belongs to the consuming selection model.
pub fn load(library: native.Library, source: qt.QObject, machine: qt.QVariant) !qt.QVariant {
    if (!std.mem.eql(u8, machine.typeName(), "PreForm::MachineTypeModel")) return error.ExpectedMachineTypeModel;
    const ids_value = qt.QVariant.new20(&.{});
    defer ids_value.delete();
    if (!preform_print_setting_ids(library.base, @ptrCast(source.ptr), ids_value.data().?)) return error.NativePrintSettingCatalogFailed;
    return snapshots(source, ids_value, machine);
}

/// Preserve an already ordered SDK choice list; no presentation sorting occurs.
pub fn snapshots(source: qt.QObject, ids_value: qt.QVariant, machine: ?qt.QVariant) !qt.QVariant {
    const ids = ids_value.toList(allocator);
    defer allocator.free(ids);
    defer for (ids) |id| id.delete();
    var entries: std.ArrayList(qt.QVariant) = .empty;
    defer {
        for (entries.items) |entry| entry.delete();
        entries.deinit(allocator);
    }
    for (ids) |id| {
        const value = try qml.invoke(source, "qml_findPrintSetting(QUuid)", &.{id});
        defer value.delete();
        if (!std.mem.eql(u8, value.typeName(), "PreForm::PrintSettings::QmlPrintSetting*")) return error.NativePrintSettingReturnTypeMismatch;
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.NativeCatalogPrintSettingUnavailable;
        const profile = qt.QObject{ .ptr = @ptrCast(pointer) };
        defer profile.delete();
        if (machine) |model| {
            const compatible = try qml.invoke(profile, "qml_supportsMachineTypeModel(PreForm::MachineTypeModel)", &.{model});
            defer compatible.delete();
            if (!compatible.toBool()) continue;
        }
        const entry = try metadata(profile);
        errdefer entry.delete();
        try entries.append(allocator, entry);
    }
    return qt.QVariant.new20(entries.items);
}

fn metadata(profile: qt.QObject) !qt.QVariant {
    var fields: std.array_hash_map.String(qt.QVariant) = .empty;
    defer {
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    inline for (.{ "id", "version", "name", "description", "materialName", "materialNameWithVersion", "materialCode", "versionedMaterialCode", "versionString", "materialIconColor", "printSettingCode", "layerThicknessAsString", "layerThicknessAsDouble", "isAdaptiveThickness", "isOpenMaterial", "requiresRevalidation", "machineTypeIdAndCapabilities" }) |name| {
        const value = profile.property(name);
        errdefer value.delete();
        if (!value.isValid()) return error.NativePrintSettingPropertyUnavailable;
        try fields.put(allocator, name, value);
    }
    const source = profile.property("source");
    defer source.delete();
    if (!source.isValid()) return error.NativePrintSettingPropertyUnavailable;
    {
        const number = qt.QVariant.new4(source.toInt());
        errdefer number.delete();
        try fields.put(allocator, "source", number);
    }
    const provider_value = profile.property("baseMaterial");
    defer provider_value.delete();
    if (!provider_value.convert2(qt.qmetatype_enums.Type.QObjectStar)) return error.NativeMaterialProviderUnavailable;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(provider_value.constData().?))).* orelse return error.NativeMaterialProviderUnavailable;
    const identity = try @import("../job_setup/material/catalog.zig").identity(.{ .ptr = @ptrCast(pointer) });
    defer identity.delete();
    var native_fields = identity.toMap(allocator);
    defer {
        for (native_fields.keys()) |key| allocator.free(key);
        for (native_fields.values()) |value| value.delete();
        native_fields.deinit(allocator);
    }
    inline for (.{ "baseCode", "group" }) |key| {
        const value = qt.QVariant.new3(native_fields.get(key) orelse return error.NativeMaterialIdentityFailed);
        errdefer value.delete();
        try fields.put(allocator, key, value);
    }
    return qt.QVariant.new22(allocator, fields);
}
