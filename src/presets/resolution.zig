//! Resolve desktop preset material selections against the native SDK registry.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const profiles = @import("../print_settings/resolver.zig");
const json = @import("../native/json_validator.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

const Map = struct {
    values: std.array_hash_map.String(qt.QVariant),

    fn init(value: qt.QVariant) !Map {
        if (value.typeId() != Type.QVariantMap) return error.ExpectedPresetSettingsObject;
        return .{ .values = value.toMap(allocator) };
    }

    fn deinit(self: *Map) void {
        for (self.values.keys()) |key| allocator.free(key);
        for (self.values.values()) |value| value.delete();
        self.values.deinit(allocator);
    }

    fn get(self: *const Map, key: []const u8) !qt.QVariant {
        return self.values.get(key) orelse error.MissingPresetSetting;
    }
};

fn requireSuccess(diagnostic: qt.QVariant) !void {
    const message = diagnostic.toString(allocator);
    defer allocator.free(message);
    if (message.len != 0) return error.PresetPrintSettingResolutionFailed;
}

/// The caller owns the selected profile. File-based and detected material forms
/// require their own resolution context and must not silently select a fallback.
pub fn resolve(global: qt.QVariant, diagnostic: qt.QVariant) !qt.QObject {
    const validation = try json.validate(try native_context.library(), global, "GlobalSettings");
    defer validation.delete();
    diagnostic.swap(validation);
    try requireSuccess(diagnostic);
    var settings = try Map.init(global);
    defer settings.deinit();
    const name = (try settings.get("machine_type")).toString(allocator);
    defer allocator.free(name);
    const model = try machineModel(name, diagnostic);
    defer model.delete();
    const identifier = try profiles.machineIdentifier(model, diagnostic);
    defer identifier.delete();
    try requireSuccess(diagnostic);
    var fields = try Map.init(identifier);
    defer fields.deinit();
    const material_value = try settings.get("material");
    if (material_value.typeId() != Type.QVariantMap) return error.UnresolvedPresetMaterialFile;
    var material = try Map.init(material_value);
    defer material.deinit();
    const object = try resolveMaterial(&material, &fields, diagnostic);
    errdefer object.delete();
    try requireSuccess(diagnostic);
    const compatible = try qml.invoke(object, "qml_supportsMachineTypeModel(PreForm::MachineTypeModel)", &.{model});
    defer compatible.delete();
    if (!compatible.toBool()) return error.PresetPrintSettingMachineMismatch;
    return object;
}

fn resolveMaterial(material: *const Map, fields: *const Map, diagnostic: qt.QVariant) !qt.QObject {
    if (material.values.get("uuid")) |id| return profiles.findProfile(id);
    const material_type = try material.get("type");
    if (material_type.typeId() != Type.QVariantMap) return error.DetectedMaterialRequiresPrinter;
    var versioned = try Map.init(material_type);
    defer versioned.deinit();
    const material_name = (try versioned.get("name")).toString(allocator);
    defer allocator.free(material_name);
    const material_code = try std.fmt.allocPrint(allocator, "{s}{d:0>2}", .{ material_name, (try versioned.get("version")).toUInt() });
    defer allocator.free(material_code);
    const code_value = qt.QVariant.new24(material_code);
    defer code_value.delete();
    var request_fields: std.array_hash_map.String(qt.QVariant) = .empty;
    defer request_fields.deinit(allocator);
    try request_fields.put(allocator, "machine_type_id", try fields.get("machine_type_id"));
    try request_fields.put(allocator, "required_capabilities", try fields.get("required_capabilities"));
    try request_fields.put(allocator, "versioned_material_code", code_value);
    try request_fields.put(allocator, "layer_thickness_mm", try material.get("thickness_mm"));
    const request = qt.QVariant.new22(allocator, request_fields);
    defer request.delete();
    const code = if (material.values.get("print_setting")) |value| value.toString(allocator) else null;
    defer if (code) |text| allocator.free(text);
    const result = try profiles.resolveProfile(request, code, diagnostic) orelse return error.PresetPrintSettingUnavailable;
    return .{ .ptr = @ptrCast(result) };
}

pub fn machineModel(name: []const u8, diagnostic: qt.QVariant) !qt.QVariant {
    if (std.mem.eql(u8, name, "Detected")) return error.DetectedMachineRequiresPrinter;
    const manager = try native_context.pluginManager();
    const collection = manager.property("machineTypes");
    defer collection.delete();
    if (!collection.canConvert2(Type.QVariantList)) return error.NativeMachineModelsUnavailable;
    const models = collection.toList(allocator);
    defer allocator.free(models);
    defer for (models) |model| model.delete();
    const biocompatible = std.mem.eql(u8, name, "Form 4B") or std.mem.eql(u8, name, "Form 4BL");
    const family = if (std.mem.eql(u8, name, "Form 4B")) "Form 4" else if (std.mem.eql(u8, name, "Form 4BL")) "Form 4L" else if (std.mem.eql(u8, name, "Fuse 1+ 30W")) "Fuse 1+" else name;
    var found: ?qt.QVariant = null;
    errdefer if (found) |model| model.delete();
    for (models) |model| {
        const metadata = try qml.invoke(manager, "qml_getMachineTypeMetadata(PreForm::MachineTypeModel)", &.{model});
        defer metadata.delete();
        const label = try qml.gadgetProperty(metadata, "longPrettyMachineType");
        defer label.delete();
        const text = label.toString(allocator);
        defer allocator.free(text);
        if (!std.mem.eql(u8, text, family)) continue;
        const identifier = try profiles.machineIdentifier(model, diagnostic);
        defer identifier.delete();
        try requireSuccess(diagnostic);
        var identity = try Map.init(identifier);
        defer identity.deinit();
        const capabilities = (try identity.get("required_capabilities")).toStringList(allocator);
        defer allocator.free(capabilities);
        defer for (capabilities) |capability| allocator.free(capability);
        const matches = if (biocompatible) capabilities.len == 1 and std.mem.eql(u8, capabilities[0], "BiocompatibleMaterials") else capabilities.len == 0;
        if (!matches) continue;
        if (found != null) return error.AmbiguousPresetMachine;
        found = qt.QVariant.new3(model);
    }
    return found orelse error.PresetMachineUnavailable;
}
