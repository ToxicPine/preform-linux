//! Original FPS conflict policy; native Qt values retain the SDK's dialog text.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
const registry = @import("server_registry");
const profiles = @import("../resolver.zig");
const Catalog = @import("catalog.zig").Catalog;
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const profile_type = "PreForm::PrintSettings::QmlPrintSetting*";
pub const content_type = "PreForm::PrintSettings::ImportConflictContent";
const content_method = "qml_makeImportConflictContent(" ++ profile_type ++ ",QUrl)";
extern fn preform_editor_profile_with_capabilities(usize, *const anyopaque, qt.QObject, *const anyopaque, usize, *?*anyopaque) callconv(.c) c_int;

pub const Kind = enum(c_int) {
    NoConflict,
    GenericConflict,
    MaterialBasedExactMatch,
    MaterialBasedVersionConflict,
    MaterialBasedContentConflict,
    MaterialBasedUnknown,
};

pub fn contentMeta() !qt.QMetaType {
    const backend = try native_context.printSettingRegistry();
    const meta = backend.metaObject();
    const index = meta.indexOfMethod(content_method);
    if (index < 0) return error.NativeConflictContentUnavailable;
    const method = meta.method(index);
    defer method.delete();
    const value = method.returnMetaType();
    errdefer value.delete();
    if (!value.isValid() or value.sizeOf2() != 120 or !std.mem.eql(u8, value.name(), content_type))
        return error.NativeConflictContentTypeMismatch;
    return value;
}

pub fn content(source: qt.QObject, incoming: qt.QObject, url: qt.QUrl) !qt.QVariant {
    const argument = try profileArgument(incoming);
    defer argument.delete();
    const path = qml.variant(Type.QUrl, @ptrCast(url.ptr));
    defer path.delete();
    return qml.invoke(source, content_method, &.{ argument, path });
}

pub fn doesConflict(source: qt.QObject, incoming: qt.QObject) !bool {
    const id = incoming.property("id");
    defer id.delete();
    const value = try qml.invoke(source, "qml_findPrintSetting(QUuid)", &.{id});
    defer value.delete();
    const existing = try object(value) orelse return false;
    defer existing.delete();
    const argument = try profileArgument(incoming);
    defer argument.delete();
    const result = try qml.invoke(existing, "qml_equalTo(" ++ profile_type ++ ")", &.{argument});
    defer result.delete();
    return !result.toBool();
}

pub fn kind(source: *Catalog, incoming: qt.QObject) !Kind {
    const backend = source.registry orelse return error.EditorRegistryUnavailable;
    const origin = incoming.property("source");
    defer origin.delete();
    if (origin.toInt() != 0) return if (try doesConflict(backend, incoming)) .GenericConflict else .NoConflict;
    const scene = try baseScene(incoming);
    // Older files can differ only in required capabilities. The original finds
    // the first material ID equal without those capabilities, then compares a
    // copy of the incoming value with the library's capabilities substituted.
    const tabs = source.sources.toList(allocator);
    defer allocator.free(tabs);
    defer for (tabs) |tab| tab.delete();
    if (tabs.len < 2) return error.EditorBuiltinSourceUnavailable;
    const values = try source.profiles(tabs[1]);
    defer values.delete();
    const rows = values.toList(allocator);
    defer allocator.free(rows);
    defer for (rows) |row| row.delete();
    var fallback: ?qt.QObject = null;
    for (rows) |row| {
        const candidate = try object(row) orelse return error.ExpectedNativePrintSetting;
        const candidate_origin = candidate.property("source");
        defer candidate_origin.delete();
        if (candidate_origin.toInt() != 0) continue;
        const candidate_scene = try baseScene(candidate);
        if (!try sameMaterial(scene, candidate_scene)) continue;
        const requested = scene.property("identifier_requiredCapabilities");
        defer requested.delete();
        const capabilities = candidate_scene.property("identifier_requiredCapabilities");
        defer capabilities.delete();
        if (try equal(requested, capabilities)) return compare(candidate, incoming);
        if (fallback == null) fallback = candidate;
    }
    if (fallback) |candidate| {
        const candidate_scene = try baseScene(candidate);
        const capabilities = candidate_scene.property("identifier_requiredCapabilities");
        defer capabilities.delete();
        const list = qt.QMetaType.new4(Type.QStringList);
        defer list.delete();
        if (!capabilities.convert(list)) return error.NativeMaterialCapabilitiesUnavailable;
        const context = try native_context.get();
        var address: ?*anyopaque = null;
        if (preform_editor_profile_with_capabilities(context.library.base, context.scene_manager, incoming, capabilities.constData().?, registry.objects.material_provider.size, &address) != 1)
            return error.NativeEditorCapabilityNormalizationFailed;
        const normalized = qt.QObject{ .ptr = @ptrCast(address orelse return error.NativeEditorCapabilityNormalizationFailed) };
        defer normalized.delete();
        return compare(candidate, normalized);
    }
    return .MaterialBasedUnknown;
}

fn compare(existing: qt.QObject, incoming: qt.QObject) !Kind {
    const old_version = existing.property("version");
    defer old_version.delete();
    const new_version = incoming.property("version");
    defer new_version.delete();
    if (old_version.toInt() != new_version.toInt()) return .MaterialBasedVersionConflict;
    return if (try profiles.shouldCopyForImport(@ptrCast(existing.ptr), @ptrCast(incoming.ptr))) .MaterialBasedContentConflict else .MaterialBasedExactMatch;
}

fn baseScene(profile: qt.QObject) !qt.QObject {
    const provider = try profiles.borrowedBaseMaterial(profile);
    const value = provider.property("material_Scene");
    defer value.delete();
    if (!std.mem.eql(u8, value.typeName(), "const knobs::Material_Scene*") and !std.mem.eql(u8, value.typeName(), "knobs::Material_Scene*"))
        return error.NativeMaterialSceneTypeMismatch;
    const pointer = value.constData() orelse return error.NativeMaterialSceneUnavailable;
    const scene = @as(*const ?*anyopaque, @ptrCast(@alignCast(pointer))).* orelse return error.NativeMaterialSceneUnavailable;
    const result = qt.QObject{ .ptr = @ptrCast(scene) };
    if (!result.inherits("knobs::Material_Scene")) return error.NativeMaterialSceneTypeMismatch;
    return result;
}

fn sameMaterial(a: qt.QObject, b: qt.QObject) !bool {
    inline for (.{ "identifier_machineTypeId", "identifier_materialCode", "identifier_printSettingCode" }) |name| {
        const first = a.property(name);
        defer first.delete();
        const second = b.property(name);
        defer second.delete();
        if (!try equal(first, second)) return false;
    }
    const adaptive_a = adaptive(a);
    const adaptive_b = adaptive(b);
    if (adaptive_a != adaptive_b) return false;
    if (adaptive_a) return true;
    const first = a.property("identifier_layerThickness_mm");
    defer first.delete();
    const second = b.property("identifier_layerThickness_mm");
    defer second.delete();
    return first.toDouble() == second.toDouble();
}

fn adaptive(scene: qt.QObject) bool {
    const enabled = scene.property("adaptiveSlice_enabledForMaterial");
    defer enabled.delete();
    const selected = scene.property("adaptiveSlice_selected");
    defer selected.delete();
    return enabled.toBool() and selected.toBool();
}

fn equal(a: qt.QVariant, b: qt.QVariant) !bool {
    const meta = a.metaType();
    defer meta.delete();
    if (a.typeId() != b.typeId() or !meta.isEqualityComparable()) return error.NativeMaterialIdentityTypeMismatch;
    return meta.equals(a.constData(), b.constData());
}

fn profileArgument(profile: qt.QObject) !qt.QVariant {
    if (!profile.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    const meta = qt.QMetaType.fromName(profile_type);
    defer meta.delete();
    if (!meta.isValid()) return error.NativePrintSettingTypeUnavailable;
    var pointer: ?*anyopaque = @ptrCast(profile.ptr);
    return qt.QVariant.new44(meta, @ptrCast(&pointer));
}

fn object(value: qt.QVariant) !?qt.QObject {
    if (!std.mem.eql(u8, value.typeName(), profile_type) and !std.mem.eql(u8, value.typeName(), "QObject*"))
        return error.NativeEditorProfileTypeMismatch;
    const data = value.constData() orelse return error.NativeEditorProfileTypeMismatch;
    const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(data))).* orelse return null;
    const result = qt.QObject{ .ptr = @ptrCast(address) };
    if (!result.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    return result;
}
