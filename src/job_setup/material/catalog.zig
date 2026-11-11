//! Original material sources and presentation without duplicating SDK databases.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const profiles = @import("../../print_settings/resolver.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
extern fn preform_last_used_material_code(usize, *const anyopaque, *const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn lastUsedCode(name: qt.QVariant) !?qt.QVariant {
    if (name.typeId() != Type.QString) return error.ExpectedNativeMaterialName;
    const library = try native_context.library();
    const source = try native_context.printSettingRegistry();
    const result = qt.QVariant.new24("");
    errdefer result.delete();
    const status = preform_last_used_material_code(library.base, @ptrCast(source.ptr), name.constData().?, result.data().?);
    if (status < 0) return error.NativeLastUsedMaterialFailed;
    if (status == 0) {
        result.delete();
        return null;
    }
    return result;
}
extern fn preform_default_material_profile(usize, *const anyopaque, *const anyopaque, *?*anyopaque) callconv(.c) c_int;

pub fn defaultProfile(machine: qt.QVariant) !?qt.QObject {
    if (!std.mem.eql(u8, machine.typeName(), "PreForm::MachineTypeModel")) return error.ExpectedMachineTypeModel;
    const library = try native_context.library();
    try profiles.loadMaterials();
    const source = try native_context.printSettingRegistry();
    var pointer: ?*anyopaque = null;
    if (preform_default_material_profile(library.base, @ptrCast(source.ptr), @ptrCast(machine.ptr), &pointer) < 0)
        return error.NativeDefaultMaterialFailed;
    return if (pointer) |value| .{ .ptr = @ptrCast(value) } else null;
}
extern fn preform_material_identity(usize, qt.QObject, *anyopaque) callconv(.c) bool;

/// Preserve base/group identity for custom as well as material-based settings.
pub fn identity(provider: qt.QObject) !qt.QVariant {
    const library = try native_context.library();
    const meta = qt.QMetaType.new4(Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (!preform_material_identity(library.base, provider, result.data().?))
        return error.NativeMaterialIdentityFailed;
    return result;
}
extern fn preform_visit_machine_materials(usize, *const anyopaque, *const anyopaque, *const fn (*anyopaque, qt.QObject, *const anyopaque, *const anyopaque) callconv(.c) bool, *anyopaque) callconv(.c) c_int;

/// Preserve the material registry's machine/capability filtering and ordering.
/// Thickness variants remain separate; the selection model groups their native
/// identities. Rich assets are independent and must not determine eligibility.
pub fn sources(machine: qt.QVariant) !qt.QVariant {
    if (!std.mem.eql(u8, machine.typeName(), "PreForm::MachineTypeModel")) return error.ExpectedMachineTypeModel;
    const library = try native_context.library();
    try profiles.loadMaterials();
    const source = try native_context.materialRegistry();
    var collector: Collector = .{};
    defer collector.values.deinit(allocator);
    defer for (collector.values.items) |value| value.delete();
    const status = preform_visit_machine_materials(library.base, @ptrCast(source.ptr), machine.constData().?, Collector.visit, &collector);
    if (collector.failure) |failure| return failure;
    if (status != 1) return error.NativeMaterialSourcesFailed;
    return qt.QVariant.new20(collector.values.items);
}
const Collector = struct {
    values: std.ArrayList(qt.QVariant) = .empty,
    failure: ?anyerror = null,
    fn visit(context: *anyopaque, provider: qt.QObject, code: *const anyopaque, group: *const anyopaque) callconv(.c) bool {
        const self: *Collector = @ptrCast(@alignCast(context));
        self.add(provider, code, group) catch |failure| {
            self.failure = failure;
            return false;
        };
        return true;
    }
    fn add(self: *Collector, provider: qt.QObject, code: *const anyopaque, group: *const anyopaque) !void {
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        defer for (fields.values()) |value| value.delete();
        const scene = provider.property("material_Scene");
        defer scene.delete();
        try put(&fields, "baseCode", qml.variant(Type.QString, code));
        try put(&fields, "group", qml.variant(Type.QString, group));
        inline for (.{ .{ "versionedMaterialCode", "identifier_materialCode" }, .{ "materialName", "identifier_materialName" }, .{ "machineTypeId", "identifier_machineTypeId" }, .{ "requiredCapabilities", "identifier_requiredCapabilities" } }) |field| {
            try put(&fields, field[0], try qml.pointerGadgetProperty(scene, field[1]));
        }
        const entry = qt.QVariant.new22(allocator, fields);
        errdefer entry.delete();
        try self.values.append(allocator, entry);
    }
    fn put(fields: *std.array_hash_map.String(qt.QVariant), name: []const u8, value: qt.QVariant) !void {
        errdefer value.delete();
        try fields.put(allocator, name, value);
    }
};
extern fn preform_material_assets(usize, *const anyopaque, *const anyopaque, *const anyopaque, *const anyopaque, *anyopaque) callconv(.c) bool;
extern fn preform_consumable_metadata(usize, *anyopaque, *anyopaque) callconv(.c) c_int;

/// Original rich copy/images/categories, independent of machine eligibility.
/// Material groups are native knob identifiers, not translated display names.
pub fn assets(codes: qt.QVariant, groups: qt.QVariant, dental: bool) !qt.QVariant {
    const library = try native_context.library();
    const images = qt.QUrl.new3("qrc:/lib/UI/icons/JobSetup/Materials/");
    defer images.delete();
    const store = qt.QUrl.new3(if (dental) "https://dental.formlabs.com/store/materials/" else "https://formlabs.com/store/materials/");
    defer store.delete();
    const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (!preform_material_assets(library.base, @ptrCast(images.ptr), @ptrCast(store.ptr), codes.constData().?, groups.constData().?, result.data().?))
        return error.NativeMaterialAssetsFailed;
    return result;
}

pub fn load() !qt.QVariant {
    const library = try native_context.library();
    const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    if (preform_consumable_metadata(library.base, result.data().?, diagnostic.data().?) != 1)
        return error.NativeConsumableMetadataFailed;
    return result;
}
