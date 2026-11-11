//! Desktop material labels over the SDK's original consumables database.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(MaterialUiHelpers);
const Type = qt.qmetatype_enums.Type;
const printers = @import("../printers/types.zig");
const Method = enum(i32) { name_from_code, name_from_scene, name_with_setting, thickness, scene_thickness, volume, mass, biocompatible, machines, droplet, description };
const methods = .{
    .{ Method.name_from_code, "qml_getMaterialNameWithVersion(QString)", "QString", .{"versionedMaterialCode"} },
    .{ Method.name_from_scene, "qml_getMaterialNameWithVersion(knobs::Material_Scene*)", "QString", .{"sceneKnobs"} },
    .{ Method.name_with_setting, "qml_getMaterialNameWithSettingAndVersion(knobs::Material_Scene*)", "QString", .{"sceneKnobs"} },
    .{ Method.thickness, "qml_formatLayerThickness_mm(double)", "QString", .{"layerThickness_mm"} },
    .{ Method.scene_thickness, "qml_formatLayerThickness_mm(knobs::Material_Scene*)", "QString", .{"sceneKnobs"} },
    .{ Method.volume, "qml_formatVolume_mL(double)", "QString", .{"volume_mL"} },
    .{ Method.mass, "qml_formatMass_g(double)", "QString", .{"mass_g"} },
    .{ Method.biocompatible, "qml_isResinBiocompatible(QString)", "bool", .{"versionedMaterialCode"} },
    .{ Method.machines, "qml_availableMachineTypesForKnobs(knobs::Material_Scene*)", "QList<PreForm::MachineTypeModel>", .{"sceneKnobs"} },
    .{ Method.droplet, "qml_getDropletIconPath(QString)", "QString", .{"versionedMaterialCode"} },
    .{ Method.description, "qml_getFullMaterialDescription(knobs::Material_Scene*,PreForm::PreFormPluginManager::PluginManager*)", "QString", .{ "sceneKnobs", "pluginManager" } },
};
extern fn preform_material_code_version_label(usize, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_material_machine_identifier(usize, *const anyopaque, qt.QVariant, qt.QVariant) callconv(.c) c_int;
extern fn preform_printer_accepts_biocompatible_material(usize, qt.QVariant, *bool) callconv(.c) c_int;

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "MaterialUiHelpers");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("UI", "MaterialUiHelpers", @ptrCast(object.ptr), null) < 0)
        return error.MaterialUiHelpersRegistrationFailed;
    return object;
}

const MaterialUiHelpers = struct {
    pub const qt_class_name = "PreForm::UI::MaterialUiHelpers";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        comptime std.debug.assert(methods.len == std.enums.values(Method).len);
        inline for (methods, 0..) |method, index| {
            comptime std.debug.assert(@intFromEnum(method[0]) == index);
            const descriptor = builder.addMethod2(method[1], method[2]);
            descriptor.setParameterNames(allocator, &method[3]);
            descriptor.delete();
        }
    }
    pub fn init(_: qt.QObject) !*MaterialUiHelpers {
        return allocator.create(MaterialUiHelpers);
    }
    pub fn deinit(self: *MaterialUiHelpers) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *MaterialUiHelpers, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        const value = switch (method) {
            .name_from_code => try materialName(qml.variant(Type.QString, args[1].?)),
            .name_from_scene, .name_with_setting, .scene_thickness, .machines, .description => scene: {
                const scene = try sceneArgument(args);
                defer scene.delete();
                break :scene switch (method) {
                    .name_from_scene => try sceneName(scene, false),
                    .name_with_setting => try sceneName(scene, true),
                    .scene_thickness => if (isNullScene(scene)) qt.QVariant.new24("") else try sceneThickness(scene),
                    .machines => try availableMachines(scene),
                    .description => try fullDescription(scene, qml.arg(?*anyopaque, args, 2).*),
                    else => unreachable,
                };
            },
            .thickness => try formatMeasurement(qml.arg(f64, args, 1).*, "mm", 3, false),
            .volume => try formatQuantity(qml.arg(f64, args, 1).*, "mL", "L"),
            .mass => try formatQuantity(qml.arg(f64, args, 1).*, "g", "kg"),
            .biocompatible => code: {
                const code = qml.variant(Type.QString, args[1].?);
                defer code.delete();
                break :code try qml.invoke(try native_context.consumables(), "isResinBiocompatible(QString)", &.{code});
            },
            .droplet => code: {
                const code = qml.variant(Type.QString, args[1].?);
                defer code.delete();
                break :code try dropletPath(code);
            },
        };
        defer value.delete();
        try qml.store(args[0], value.typeId(), value);
    }
    fn sceneArgument(args: qml.Args) !qt.QVariant {
        const meta = qt.QMetaType.fromName("knobs::Material_Scene*");
        defer meta.delete();
        if (!meta.isValid() or meta.sizeOf2() != @sizeOf(usize)) return error.NativeMaterialScenePointerUnavailable;
        return qt.QVariant.new44(meta, args[1].?);
    }
    fn isNullScene(scene: qt.QVariant) bool {
        return @as(*const ?*anyopaque, @ptrCast(@alignCast(scene.constData().?))).* == null;
    }
    fn sceneName(scene: qt.QVariant, include_setting: bool) !qt.QVariant {
        if (isNullScene(scene)) return qt.QVariant.new24("");
        const name = try qml.pointerGadgetProperty(scene, "identifier_materialName");
        defer name.delete();
        const code = try qml.pointerGadgetProperty(scene, "identifier_materialCode");
        defer code.delete();
        const version = qt.QVariant.new24("");
        defer version.delete();
        if (preform_material_code_version_label((try native_context.library()).base, code.constData().?, version.data().?) != 1)
            return error.NativeMaterialVersionLabelFailed;
        const name_text = name.toString(allocator);
        defer allocator.free(name_text);
        const version_text = version.toString(allocator);
        defer allocator.free(version_text);
        const label = try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ name_text, if (version_text.len > 0) " " else "", version_text });
        defer allocator.free(label);
        if (!include_setting) return qt.QVariant.new24(label);
        const setting = try qml.pointerGadgetProperty(scene, "identifier_printSettingName");
        defer setting.delete();
        const setting_text = setting.toString(allocator);
        defer allocator.free(setting_text);
        const text = try std.fmt.allocPrint(allocator, "{s} ({s})", .{ label, setting_text });
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    fn sceneThickness(scene: qt.QVariant) !qt.QVariant {
        const number = try qml.pointerGadgetProperty(scene, "identifier_layerThickness_mm");
        defer number.delete();
        return formatMeasurement(number.toDouble(), "mm", 3, false);
    }
    fn dropletPath(code: qt.QVariant) !qt.QVariant {
        const recognized = try qml.invoke(try native_context.consumables(), "isMaterialCodeRecognized(QString)", &.{code});
        defer recognized.delete();
        if (!recognized.toBool()) return qt.QVariant.new24("qrc:/lib/UI/icons/resin_droplets/Unknown.svg");
        const text = code.toString(allocator);
        defer allocator.free(text);
        const path = try std.fmt.allocPrint(allocator, "qrc:/lib/UI/icons/resin_droplets/{s}.svg", .{text[0..@min(6, text.len)]});
        defer allocator.free(path);
        return qt.QVariant.new24(path);
    }
    fn fullDescription(scene: qt.QVariant, plugin_pointer: ?*anyopaque) !qt.QVariant {
        const pointer = plugin_pointer orelse return qt.QVariant.new24("");
        if (isNullScene(scene)) return qt.QVariant.new24("");
        const plugin = qt.QObject{ .ptr = @ptrCast(pointer) };
        if (!plugin.inherits("PreForm::PreFormPluginManager::PluginManager")) return error.ExpectedNativePluginManager;
        const id = try qml.pointerGadgetProperty(scene, "identifier_machineTypeId");
        defer id.delete();
        const capabilities = try qml.pointerGadgetProperty(scene, "identifier_requiredCapabilities");
        defer capabilities.delete();
        const identity = qt.QVariant.new();
        defer identity.delete();
        if (preform_material_machine_identifier((try native_context.library()).base, id.constData().?, capabilities, identity) != 1)
            return error.NativeMaterialMachineIdentifierFailed;
        const model = try qml.invoke(plugin, "qml_createMachineTypeModel(PreForm::MachineType::IdAndCapabilities)", &.{identity});
        defer model.delete();
        const metadata = try qml.invoke(plugin, "qml_getMachineTypeMetadata(PreForm::MachineTypeModel)", &.{model});
        defer metadata.delete();
        const machine = if (metadata.isValid()) try qml.gadgetProperty(metadata, "prettyMachineType") else qt.QVariant.new24("");
        defer machine.delete();
        const name = try sceneName(scene, true);
        defer name.delete();
        const enabled = try qml.pointerGadgetProperty(scene, "adaptiveSlice_enabledForMaterial");
        defer enabled.delete();
        const selected = try qml.pointerGadgetProperty(scene, "adaptiveSlice_selected");
        defer selected.delete();
        const thickness = if (enabled.toBool() and selected.toBool()) translated: {
            const text = qt.QCoreApplication.translate(allocator, qt_class_name, "Adaptive");
            defer allocator.free(text);
            break :translated qt.QVariant.new24(text);
        } else try sceneThickness(scene);
        defer thickness.delete();
        const machine_text = machine.toString(allocator);
        defer allocator.free(machine_text);
        const name_text = name.toString(allocator);
        defer allocator.free(name_text);
        const thickness_text = thickness.toString(allocator);
        defer allocator.free(thickness_text);
        const text = try std.fmt.allocPrint(allocator, "{s}{s}{s}, {s}", .{ machine_text, if (machine_text.len > 0) ", " else "", name_text, thickness_text });
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    fn availableMachines(scene: qt.QVariant) !qt.QVariant {
        var accepted: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (accepted.items) |machine| machine.delete();
            accepted.deinit(allocator);
        }
        if (!isNullScene(scene)) {
            const manager = try native_context.pluginManager();
            const machines = manager.property("machineTypes");
            defer machines.delete();
            const types = try printers.sources(machines);
            defer types.delete();
            const entries = types.toList(allocator);
            defer allocator.free(entries);
            defer for (entries) |entry| entry.delete();
            const allowed = try qml.pointerGadgetProperty(scene, "identifier_allowedMachineTypeIds");
            defer allowed.delete();
            const allowed_ids = allowed.toList(allocator);
            defer allocator.free(allowed_ids);
            defer for (allowed_ids) |id| id.delete();
            const code = try qml.pointerGadgetProperty(scene, "identifier_materialCode");
            defer code.delete();
            const bio = try qml.invoke(try native_context.consumables(), "isResinBiocompatible(QString)", &.{code});
            defer bio.delete();
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            for (entries) |entry| {
                const show_all = try qml.gadgetProperty(entry, "isShowAll");
                defer show_all.delete();
                if (show_all.toBool()) continue;
                if (bio.toBool()) {
                    var supported = false;
                    if (preform_printer_accepts_biocompatible_material((try native_context.library()).base, entry, &supported) != 1)
                        return error.NativePrinterBiocompatibilityFailed;
                    if (!supported) continue;
                }
                const details = try printers.details(null, entry);
                defer details.delete();
                var fields = details.toMap(allocator);
                defer {
                    for (fields.keys()) |key| allocator.free(key);
                    for (fields.values()) |value| value.delete();
                    fields.deinit(allocator);
                }
                const supported = (fields.get("supportedMachineTypes") orelse return error.NativePrinterMachinesUnavailable).toList(allocator);
                defer allocator.free(supported);
                defer for (supported) |machine| machine.delete();
                for (supported) |machine| {
                    var duplicate = false;
                    for (accepted.items) |previous| {
                        if (printers.sameMachine(previous, machine)) {
                            duplicate = true;
                            break;
                        }
                    }
                    if (duplicate) continue;
                    const identity = try @import("../print_settings/resolver.zig").machineIdentifier(machine, diagnostic);
                    defer identity.delete();
                    var identity_fields = identity.toMap(allocator);
                    defer {
                        for (identity_fields.keys()) |key| allocator.free(key);
                        for (identity_fields.values()) |value| value.delete();
                        identity_fields.deinit(allocator);
                    }
                    const id = identity_fields.get("machine_type_id") orelse return error.NativeMachineIdentifierUnavailable;
                    const meta = id.metaType();
                    defer meta.delete();
                    for (allowed_ids) |allowed_id| {
                        if (meta.equals(id.constData(), allowed_id.constData())) {
                            const copy = qt.QVariant.new3(machine);
                            errdefer copy.delete();
                            try accepted.append(allocator, copy);
                            break;
                        }
                    }
                }
            }
        }
        const list = qt.QVariant.new20(accepted.items);
        defer list.delete();
        return printers.machineList(list);
    }
    fn materialName(code: qt.QVariant) !qt.QVariant {
        defer code.delete();
        const properties = try native_context.consumables();
        const mismatch = properties.property("mismatchPrefix");
        defer mismatch.delete();
        const meta = code.metaType();
        defer meta.delete();
        const value = if (meta.equals(code.constData(), mismatch.constData())) translated: {
            const text = qt.QCoreApplication.translate(allocator, "PreForm::UI::MaterialUiHelpers", "Mismatch");
            defer allocator.free(text);
            break :translated qt.QVariant.new24(text);
        } else try qml.invoke(properties, "materialCodeToNameWithVersion(QString)", &.{code});
        return value;
    }
    fn formatQuantity(number: f64, unit: [:0]const u8, scaled_unit: [:0]const u8) !qt.QVariant {
        const scaled = if (number > 1000) number / 1000 else number;
        return formatMeasurement(scaled, if (number > 1000) scaled_unit else unit, 2, scaled > 0 and scaled < 0.005);
    }
    fn formatMeasurement(number: f64, unit_name: [:0]const u8, precision: i32, below_minimum: bool) !qt.QVariant {
        const locale = qt.QLocale.new();
        defer locale.delete();
        const formatted = locale.toString32(allocator, if (below_minimum) 0.01 else number, 'f', precision);
        defer allocator.free(formatted);
        const unit = qt.QCoreApplication.translate(allocator, "PreForm::UI::UnitLabels", unit_name);
        defer allocator.free(unit);
        const text = try std.fmt.allocPrint(allocator, "{s}{s}\u{00a0}{s}", .{ if (below_minimum) "<\u{00a0}" else "", formatted, unit });
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
};
