//! Construction and updates for controller-owned job-setup step objects.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const thickness = @import("thickness_step.zig");
const choices = @import("choices.zig");
const print_step = @import("print/step.zig");
const material_step = @import("material/step.zig");
const printer_step = @import("printer/step.zig");
const MaterialIdentity = @import("material/identity.zig").Identity;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Factory);
const Type = qt.qmetatype_enums.Type;

pub fn register() !void {
    try @import("material/version.zig").register();
    try @import("material/card.zig").register();
    try @import("material/group.zig").register();
    try @import("material/selection.zig").register();
    try thickness.register();
    try print_step.register();
    try material_step.register();
    try @import("printer/types.zig").register();
    try printer_step.register();
    try @import("dental/orientation.zig").register();
    try @import("dental/preset_banner.zig").register();
    try @import("section.zig").register();
    try @import("state.zig").register();
    try @import("device/empty.zig").register();
    if (@import("../native/context.zig").library()) |_| {
        try @import("dental/supports.zig").register();
        try @import("dental/preset_selection.zig").register();
        try @import("dental/select_preset.zig").register();
        try @import("dental/select_template.zig").register();
        try @import("device/core.zig").register();
        try @import("device/fleet.zig").register();
        try @import("controller.zig").register();
        try @import("dental/controller.zig").register();
        try @import("../presets/apply_controller.zig").register();
    } else |_| {}
    try Object.register("LibPreForm.Native", "JobSetupStepFactory");
}
const Mode = enum { create, refresh };
const CardKind = enum { card, group };

const Factory = struct {
    object: qt.QObject,
    message: []const u8 = "",

    // Declaration order is the Qt method order. Each signature, result type and
    // handler live together; adding/reordering entries cannot shift dispatch.
    const methods = .{
        .{ "thickness(QVariant,QString,QVariant,int)", Type.QObjectStar, newThickness },
        .{ "configureThickness(QObject*,QVariant,QString,QVariant,int)", Type.Bool, refreshThickness },
        .{ "selectedThickness(QObject*)", Type.QVariant, selectedThickness },
        .{ "setVisible(QObject*,bool)", Type.Void, setStepVisibility },
        .{ "printSettings(QVariantMap,QObject*,QVariantMap,int)", Type.QObjectStar, createPrintSettingsStep },
        .{ "configurePrintSettings(QObject*,QVariantMap,QObject*,QVariantMap,int)", Type.Bool, configurePrintSettingsStep },
        .{ "updatedPrintSetting(QObject*)", Type.QObjectStar, updatedPrintSetting },
        .{ "printerCapabilities(QVariant)", Type.QVariantMap, printerCapabilities },
        .{ "materialVersion(QObject*)", Type.QObjectStar, materialVersion },
        .{ "materialMetadata()", Type.QVariantMap, materialMetadata },
        .{ "materialCard(QVariantList,QVariantMap,QString)", Type.QObjectStar, newCard },
        .{ "materialGroup(QVariantList,QVariantMap,QString)", Type.QObjectStar, newGroup },
        .{ "selectedMaterialCode(QObject*)", Type.QString, materialCode },
        .{ "materialSelection(QVariantList,QString)", Type.QObjectStar, newMaterialSelection },
        .{ "materialAssets(QStringList,QStringList,bool)", Type.QVariantMap, materialAssets },
        .{ "materialSources(QVariant)", Type.QVariantList, materialSources },
        .{ "defaultMaterialProfile(QVariant)", Type.QObjectStar, defaultMaterial },
        .{ "materialCatalog(QVariant,bool,QVariant)", Type.QObjectStar, newMaterialCatalog },
        .{ "materialStep(QVariant,QVariant,bool,QStringList,int)", Type.QObjectStar, createMaterialStep },
        .{ "configureMaterialStep(QObject*,QVariant,QVariant,bool,QStringList,int)", Type.Bool, configureMaterialStep },
        .{ "printerTypes(QObject*,QVariant,QVariant)", Type.QObjectStar, newPrinterTypes },
        .{ "configurePrinterTypes(QObject*,QObject*,QVariant)", Type.Bool, refreshPrinterTypes },
        .{ "printerStep(QObject*,QVariant,QVariant,QVariant,int)", Type.QObjectStar, newPrinter },
        .{ "configurePrinterStep(QObject*,QObject*,QVariant,QVariant,QVariant,int)", Type.Bool, refreshPrinter },
        .{ "printerStepMachine(QObject*)", Type.QVariant, printerMachine },
        .{ "section(QString,QVariantList)", Type.QObjectStar, newSection },
        .{ "configureSection(QObject*,QVariantList)", Type.Bool, refreshSection },
        .{ "jobSetup(QObject*,QObject*,QObject*,QVariantMap,QStringList,bool)", Type.QObjectStar, newJobSetup },
        .{ "cameraPolicy(QVariant)", Type.QVariantMap, cameraPolicy },
        .{ "deviceInfoData(QObject*,QObject*)", Type.QVariantMap, deviceInfoData },
        .{ "coreDeviceInfo(QObject*,QObject*)", Type.QObjectStar, coreDeviceInfo },
        .{ "emptyDeviceInfo()", Type.QObjectStar, emptyDeviceInfo },
        .{ "fleetMemberData(QObject*,QString,QString)", Type.QVariantMap, fleetMemberData },
        .{ "deviceMaterialDescription(QObject*,QString)", Type.QString, deviceMaterialDescription },
        .{ "fleetCategories(QObject*,QVariantMap)", Type.QVariantList, fleetCategories },
        .{ "fleetDeviceInfo(QObject*,QObject*)", Type.QObjectStar, fleetDeviceInfo },
        .{ "copySceneKnobs(QObject*)", Type.QObjectStar, copySceneKnobs },
        .{ "scenePrintSetting(QObject*)", Type.QObjectStar, scenePrintSetting },
        .{ "sceneKnobsEqual(QObject*,QObject*)", Type.Bool, sceneKnobsEqual },
        .{ "supportKnobsEqual(QObject*,QObject*)", Type.Bool, supportKnobsEqual },
        .{ "upstreamVersion()", Type.QString, upstreamVersion },
        .{ "configureJobSetup(QObject*,QObject*,QVariant,QObject*,QObject*,QVariantMap,QStringList,bool)", Type.Bool, configureJobSetup },
        .{ "presetSelection(QVariantList,QObject*)", Type.QObjectStar, newPresetSelection },
        .{ "presetStep(QObject*,QObject*,int)", Type.QObjectStar, newPresetStep },
        .{ "configurePresetStep(QObject*,QObject*,QObject*)", Type.Bool, configurePresetStep },
        .{ "presetStepSelection(QObject*)", Type.QObjectStar, presetStepSelection },
        .{ "dentalPrinterTypes()", Type.QObjectStar, dentalPrinterTypes },
        .{ "templateStep(QObject*,QObject*,int)", Type.QObjectStar, newTemplateStep },
        .{ "configureTemplateStep(QObject*,QObject*,QObject*)", Type.Bool, configureTemplateStep },
        .{ "templateStepSelection(QObject*)", Type.QObjectStar, templateStepSelection },
        .{ "templateStepFilter(QObject*,QVariant)", Type.Bool, templateStepFilter },
        .{ "orientationStep(int,int)", Type.QObjectStar, newOrientationStep },
        .{ "configureOrientationStep(QObject*,int,QVariant)", Type.Bool, configureOrientationStep },
        .{ "orientationSettings(QObject*)", Type.QVariantMap, orientationSettings },
        .{ "supportsStep(int)", Type.QObjectStar, newSupportsStep },
        .{ "configureSupportsStep(QObject*,QObject*,bool)", Type.Bool, configureSupportsStep },
        .{ "supportSettings(QObject*)", Type.QVariantMap, supportSettings },
        .{ "dentalPresetBanner()", Type.QObjectStar, newDentalPresetBanner },
    };
    const method_offset = 1; // The local errorChanged signal precedes the table.

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("errorChanged()");
        signal.delete();
        const property = builder.addProperty32("error", "QString", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
        inline for (methods) |entry| {
            const meta = qt.QMetaType.new4(entry[1]);
            defer meta.delete();
            const method = builder.addMethod2(entry[0], meta.name());
            method.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Factory {
        const self = try allocator.create(Factory);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }
    fn setError(self: *Factory, message: []const u8) void {
        if (std.mem.eql(u8, self.message, message)) return;
        self.message = message;
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    pub fn dispatch(self: *Factory, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            const value = qt.QVariant.new24(self.message);
            defer value.delete();
            try writeValue(Type.QString, args[0].?, value);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            inline for (methods, 0..) |entry, position| {
                if (index == position + method_offset) {
                    if (args[0]) |destination| switch (entry[1]) {
                        Type.Void => {},
                        Type.Bool => qml.arg(bool, args, 0).* = false,
                        Type.QObjectStar => qml.arg(?*anyopaque, args, 0).* = null,
                        else => {
                            qt.QMetaType.destruct(entry[1], destination);
                            _ = qt.QMetaType.construct(entry[1], destination, null);
                        },
                    };
                    const result = entry[2](self, args) catch |failure| {
                        self.setError(@errorName(failure));
                        return;
                    };
                    defer if (@TypeOf(result) == qt.QVariant) result.delete();
                    self.setError("");
                    if (args[0]) |destination| switch (entry[1]) {
                        Type.Void => {},
                        Type.Bool => qml.arg(bool, args, 0).* = result,
                        Type.QObjectStar => qml.arg(?*anyopaque, args, 0).* = result,
                        else => try writeValue(entry[1], destination, result),
                    };
                    return;
                }
            }
        }
    }
    fn writeValue(type_id: i32, destination: *anyopaque, value: qt.QVariant) !void {
        if (type_id != Type.QVariant and value.typeId() != type_id) return error.FactoryResultTypeMismatch;
        qt.QMetaType.destruct(type_id, destination);
        _ = qt.QMetaType.construct(type_id, destination, if (type_id == Type.QVariant) @ptrCast(value.ptr) else value.constData());
    }
    fn objectArgument(args: qml.Args, index: usize, comptime failure: anyerror) !qt.QObject {
        const pointer = qml.arg(?*anyopaque, args, index).* orelse return failure;
        return .{ .ptr = @ptrCast(pointer) };
    }
    fn newPresetSelection(self: *Factory, args: qml.Args) !?*anyopaque {
        const input = qml.variant(Type.QVariantList, args[1].?);
        defer input.delete();
        const initial = qml.arg(?*anyopaque, args, 2).*;
        const model = try @import("dental/preset_selection.zig").create(self.object, input, if (initial) |address| qt.QObject{ .ptr = @ptrCast(address) } else null);
        return @ptrCast(model.object.ptr);
    }
    fn optionalObject(args: qml.Args, index: usize) ?qt.QObject {
        const address = qml.arg(?*anyopaque, args, index).* orelse return null;
        return .{ .ptr = @ptrCast(address) };
    }
    fn newPresetStep(self: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/select_preset.zig").create(self.object, optionalObject(args, 1), optionalObject(args, 2), qml.arg(i32, args, 3).*);
        return @ptrCast(instance.base.object.ptr);
    }
    fn configurePresetStep(_: *Factory, args: qml.Args) !bool {
        const instance = try @import("dental/select_preset.zig").from(try objectArgument(args, 1, error.ExpectedSelectPresetStep));
        if (optionalObject(args, 3)) |value| _ = try @import("../presets/preset.zig").state(value);
        try instance.setRegistry(optionalObject(args, 2));
        try instance.select(optionalObject(args, 3));
        return true;
    }
    fn presetStepSelection(_: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/select_preset.zig").from(try objectArgument(args, 1, error.ExpectedSelectPresetStep));
        const value = instance.selected orelse return null;
        const snapshot = try @import("../presets/preset.zig").copy(null, value);
        qt.QJSEngine.setObjectOwnership(snapshot, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return @ptrCast(snapshot.ptr);
    }
    fn dentalPrinterTypes(self: *Factory, _: qml.Args) !?*anyopaque {
        const instance = try @import("printer/types.zig").createDental(self.object);
        return @ptrCast(instance.object.ptr);
    }
    fn newTemplateStep(self: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/select_template.zig").create(self.object, optionalObject(args, 1), optionalObject(args, 2), qml.arg(i32, args, 3).*);
        return @ptrCast(instance.base.object.ptr);
    }
    fn configureTemplateStep(_: *Factory, args: qml.Args) !bool {
        const instance = try @import("dental/select_template.zig").from(try objectArgument(args, 1, error.ExpectedSelectTemplateStep));
        if (optionalObject(args, 3)) |value| _ = try @import("../presets/preset.zig").state(value);
        try instance.setRegistry(optionalObject(args, 2));
        try instance.select(optionalObject(args, 3));
        return true;
    }
    fn templateStepSelection(_: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/select_template.zig").from(try objectArgument(args, 1, error.ExpectedSelectTemplateStep));
        const value = instance.selected orelse return null;
        const snapshot = try @import("../presets/preset.zig").copy(null, value);
        qt.QJSEngine.setObjectOwnership(snapshot, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return @ptrCast(snapshot.ptr);
    }
    fn templateStepFilter(_: *Factory, args: qml.Args) !bool {
        const instance = try @import("dental/select_template.zig").from(try objectArgument(args, 1, error.ExpectedSelectTemplateStep));
        try instance.setFilter(.{ .ptr = @ptrCast(args[2].?) });
        return true;
    }
    fn newDentalPresetBanner(self: *Factory, _: qml.Args) !?*anyopaque {
        const object = try @import("dental/preset_banner.zig").create(self.object);
        return @ptrCast(object.ptr);
    }
    fn newSupportsStep(self: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/supports.zig").create(self.object, qml.arg(i32, args, 1).*);
        return @ptrCast(instance.base.object.ptr);
    }
    fn configureSupportsStep(_: *Factory, args: qml.Args) !bool {
        const instance = try @import("dental/supports.zig").from(try objectArgument(args, 1, error.ExpectedSupportsStep));
        try instance.configure(try objectArgument(args, 2, error.ExpectedNativePrintSetting));
        instance.setShowBreakaway(qml.arg(bool, args, 3).*);
        return true;
    }
    fn supportSettings(_: *Factory, args: qml.Args) !qt.QVariant {
        const instance = try @import("dental/supports.zig").from(try objectArgument(args, 1, error.ExpectedSupportsStep));
        return instance.toQml();
    }
    fn newOrientationStep(self: *Factory, args: qml.Args) !?*anyopaque {
        const instance = try @import("dental/orientation.zig").create(self.object, qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*);
        return @ptrCast(instance.base.object.ptr);
    }
    fn configureOrientationStep(_: *Factory, args: qml.Args) !bool {
        const orientation = @import("dental/orientation.zig");
        const instance = try orientation.from(try objectArgument(args, 1, error.ExpectedOrientationStep));
        const choice = std.enums.fromInt(orientation.Choice, qml.arg(i32, args, 2).*) orelse return error.ExpectedOrientationChoice;
        const value = qt.QVariant{ .ptr = @ptrCast(args[3].?) };
        const angle: ?f64 = if (value.isNull() or !value.isValid()) null else switch (value.typeId()) {
            Type.Double, Type.Int, Type.UInt, Type.LongLong, Type.ULongLong => value.toDouble(),
            else => return error.ExpectedOrientationAngle,
        };
        instance.select(choice);
        if (angle) |degrees| instance.setDegrees(degrees);
        return true;
    }
    fn orientationSettings(_: *Factory, args: qml.Args) !qt.QVariant {
        const instance = try @import("dental/orientation.zig").from(try objectArgument(args, 1, error.ExpectedOrientationStep));
        const value = instance.settings();
        const enabled = qt.QVariant.new8(value.enabled);
        defer enabled.delete();
        var angles: [3]qt.QVariant = undefined;
        for (&angles, value.rotation) |*angle, degrees| angle.* = qt.QVariant.new9(degrees);
        defer for (angles) |angle| angle.delete();
        const rotation = qt.QVariant.new20(&angles);
        defer rotation.delete();
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        try fields.put(allocator, "enabled", enabled);
        try fields.put(allocator, "rotation", rotation);
        return qt.QVariant.new22(allocator, fields);
    }
    fn newThickness(self: *Factory, args: qml.Args) !?*anyopaque {
        return self.configureThickness(.create, args);
    }
    fn refreshThickness(self: *Factory, args: qml.Args) !bool {
        _ = try self.configureThickness(.refresh, args);
        return true;
    }
    fn createPrintSettingsStep(self: *Factory, args: qml.Args) !?*anyopaque {
        return self.configurePrint(.create, args);
    }
    fn configurePrintSettingsStep(self: *Factory, args: qml.Args) !bool {
        _ = try self.configurePrint(.refresh, args);
        return true;
    }
    fn createMaterialStep(self: *Factory, args: qml.Args) !?*anyopaque {
        return self.configureMaterial(.create, args);
    }
    fn configureMaterialStep(self: *Factory, args: qml.Args) !bool {
        _ = try self.configureMaterial(.refresh, args);
        return true;
    }
    fn newPrinter(self: *Factory, args: qml.Args) !?*anyopaque {
        return self.configurePrinter(.create, args);
    }
    fn refreshPrinter(self: *Factory, args: qml.Args) !bool {
        _ = try self.configurePrinter(.refresh, args);
        return true;
    }
    fn newCard(self: *Factory, args: qml.Args) !?*anyopaque {
        return @ptrCast((try self.materialObject(.card, args)).ptr);
    }
    fn newGroup(self: *Factory, args: qml.Args) !?*anyopaque {
        return @ptrCast((try self.materialObject(.group, args)).ptr);
    }
    fn printerCapabilities(_: *Factory, args: qml.Args) !qt.QVariant {
        return @import("print/options.zig").printerCapabilities(.{ .ptr = @ptrCast(args[1].?) });
    }
    fn cameraPolicy(_: *Factory, args: qml.Args) !qt.QVariant {
        const catalog = @import("../printers/types.zig");
        const policy = try catalog.cameraPolicy(.{ .ptr = @ptrCast(args[1].?) });
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        defer for (fields.values()) |value| value.delete();
        inline for (@typeInfo(catalog.CameraPolicy).@"struct".fields) |field| {
            const value = if (field.type == bool) qt.QVariant.new8(@field(policy, field.name)) else qt.QVariant.new9(@field(policy, field.name));
            errdefer value.delete();
            try fields.put(allocator, field.name, value);
        }
        return qt.QVariant.new22(allocator, fields);
    }
    fn deviceInfoData(_: *Factory, args: qml.Args) !qt.QVariant {
        const provider = try objectArgument(args, 1, error.ExpectedPrinterListProvider);
        const printer = try objectArgument(args, 2, error.ExpectedNativePrinter);
        const data = @import("device/data.zig");
        const library = try @import("../native/context.zig").library();
        var source = try data.retain(provider, printer);
        defer source.release(library);
        return data.read(provider, .{ .ptr = @ptrCast(source.object.?) });
    }
    fn coreDeviceInfo(self: *Factory, args: qml.Args) !?*anyopaque {
        const provider = try objectArgument(args, 1, error.ExpectedPrinterListProvider);
        const printer = try objectArgument(args, 2, error.ExpectedNativePrinter);
        const model = try @import("device/core.zig").create(self.object, provider, printer);
        return @ptrCast(model.base.object.ptr);
    }
    fn emptyDeviceInfo(self: *Factory, _: qml.Args) !?*anyopaque {
        const model = try @import("device/empty.zig").create(self.object);
        return @ptrCast(model.base.object.ptr);
    }
    fn fleetMemberData(_: *Factory, args: qml.Args) !qt.QVariant {
        const provider = try objectArgument(args, 1, error.ExpectedPrinterListProvider);
        const machine = qml.variant(Type.QString, args[2].?);
        defer machine.delete();
        const serial = qml.variant(Type.QString, args[3].?);
        defer serial.delete();
        const data = @import("device/data.zig");
        var source = try data.find(provider, machine, serial) orelse {
            const meta = qt.QMetaType.new4(Type.QVariantMap);
            defer meta.delete();
            return qt.QVariant.new2(meta);
        };
        defer source.release(@import("../native/context.zig").library() catch unreachable);
        return data.member(.{ .ptr = @ptrCast(source.object.?) });
    }
    fn deviceMaterialDescription(_: *Factory, args: qml.Args) !qt.QVariant {
        const printer = try objectArgument(args, 1, error.ExpectedNativePrinter);
        const code = qml.variant(Type.QString, args[2].?);
        defer code.delete();
        return (try @import("device/data.zig").materialDescription(printer, code)) orelse qt.QVariant.new24("");
    }
    fn fleetCategories(self: *Factory, args: qml.Args) !qt.QVariant {
        const provider = try objectArgument(args, 1, error.ExpectedPrinterListProvider);
        const membership = qml.variant(Type.QVariantMap, args[2].?);
        defer membership.delete();
        return @import("device/fleet_categories.zig").snapshot(self.object, provider, membership);
    }
    fn fleetDeviceInfo(self: *Factory, args: qml.Args) !?*anyopaque {
        const provider = try objectArgument(args, 1, error.ExpectedPrinterListProvider);
        const queue = try objectArgument(args, 2, error.ExpectedCloudQueue);
        const model = try @import("device/fleet.zig").create(self.object, provider, queue);
        return @ptrCast(model.base.object.ptr);
    }
    fn copySceneKnobs(self: *Factory, args: qml.Args) !?*anyopaque {
        const source = try objectArgument(args, 1, error.ExpectedMaterialScene);
        const copy = try @import("native.zig").copyScene(source);
        copy.setParent(self.object);
        return @ptrCast(copy.ptr);
    }
    fn scenePrintSetting(self: *Factory, args: qml.Args) !?*anyopaque {
        const scene = try objectArgument(args, 1, error.ExpectedMaterialScene);
        const profile = try @import("native.zig").sceneProfile(scene) orelse return null;
        profile.setParent(self.object);
        return @ptrCast(profile.ptr);
    }
    fn sceneKnobsEqual(_: *Factory, args: qml.Args) !bool {
        const left = try objectArgument(args, 1, error.ExpectedMaterialScene);
        const right = try objectArgument(args, 2, error.ExpectedMaterialScene);
        return @import("native.zig").equal(.scene, left, right);
    }
    fn supportKnobsEqual(_: *Factory, args: qml.Args) !bool {
        const left = try objectArgument(args, 1, error.ExpectedSupportSettings);
        const right = try objectArgument(args, 2, error.ExpectedSupportSettings);
        return @import("native.zig").equal(.supports, left, right);
    }
    fn upstreamVersion(_: *Factory, _: qml.Args) !qt.QVariant {
        return @import("native.zig").upstreamVersion();
    }
    fn materialVersion(self: *Factory, args: qml.Args) !?*anyopaque {
        return @ptrCast((try @import("material/version.zig").create(self.object, qml.arg(?*anyopaque, args, 1).*)).object.ptr);
    }
    fn materialMetadata(_: *Factory, _: qml.Args) !qt.QVariant {
        return @import("material/catalog.zig").load();
    }
    fn newMaterialSelection(self: *Factory, args: qml.Args) !?*anyopaque {
        const input = qml.variant(Type.QVariantList, args[1].?);
        defer input.delete();
        const code = qml.variant(Type.QString, args[2].?);
        defer code.delete();
        const model = try @import("material/selection.zig").create(self.object, input, code);
        return @ptrCast(model.object.ptr);
    }
    fn materialSources(_: *Factory, args: qml.Args) !qt.QVariant {
        return @import("material/catalog.zig").sources(.{ .ptr = @ptrCast(args[1].?) });
    }
    fn defaultMaterial(self: *Factory, args: qml.Args) !?*anyopaque {
        const value = try @import("material/catalog.zig").defaultProfile(.{ .ptr = @ptrCast(args[1].?) });
        if (value) |profile| {
            profile.setParent(self.object);
            return @ptrCast(profile.ptr);
        }
        return null;
    }
    fn newMaterialCatalog(self: *Factory, args: qml.Args) !?*anyopaque {
        const code = try MaterialIdentity.parse(.{ .ptr = @ptrCast(args[3].?) });
        defer code.deinit();
        return @ptrCast((try @import("material/policy.zig").create(self.object, .{ .ptr = @ptrCast(args[1].?) }, qml.arg(bool, args, 2).*, code)).object.ptr);
    }
    fn newPrinterTypes(self: *Factory, args: qml.Args) !?*anyopaque {
        const source = try objectArgument(args, 1, error.ExpectedJobSetupPrintersListModel);
        const model = try @import("printer/types.zig").create(self.object, source, .{ .ptr = @ptrCast(args[2].?) }, .{ .ptr = @ptrCast(args[3].?) });
        return @ptrCast(model.object.ptr);
    }
    fn refreshPrinterTypes(_: *Factory, args: qml.Args) !bool {
        const target = try objectArgument(args, 1, error.ExpectedPrinterTypeListModel);
        const source = try objectArgument(args, 2, error.ExpectedJobSetupPrintersListModel);
        const model = try @import("printer/types.zig").from(target);
        try model.configure(source, .{ .ptr = @ptrCast(args[3].?) });
        return true;
    }
    fn printerMachine(_: *Factory, args: qml.Args) !qt.QVariant {
        const target = try printer_step.from(try objectArgument(args, 1, error.ExpectedSelectPrinterStep));
        return target.machine();
    }
    fn newSection(self: *Factory, args: qml.Args) !?*anyopaque {
        const title = qml.variant(Type.QString, args[1].?);
        defer title.delete();
        const members = qml.variant(Type.QVariantList, args[2].?);
        defer members.delete();
        return @ptrCast((try @import("section.zig").create(self.object, title, members)).object.ptr);
    }
    fn newJobSetup(self: *Factory, args: qml.Args) !?*anyopaque {
        const source = try objectArgument(args, 1, error.ExpectedJobSetupPrintersListModel);
        const printer = try objectArgument(args, 2, error.ExpectedNativePrinter);
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const supplied = qml.arg(?*anyopaque, args, 3).*;
        const pointer = supplied orelse try @import("../print_settings/resolver.zig").activeProfile(diagnostic) orelse return error.ExpectedNativePrintSetting;
        const initial = qt.QObject{ .ptr = @ptrCast(pointer) };
        defer if (supplied == null) initial.delete();
        const input = qml.variant(Type.QVariantMap, args[4].?);
        defer input.delete();
        const config = try print_step.Config.parse(input);
        defer config.deinit();
        const filters = qml.variant(Type.QStringList, args[5].?);
        defer filters.delete();
        const state = try @import("state.zig").create(self.object, source, printer, initial, config, filters, qml.arg(bool, args, 6).*);
        return @ptrCast(state.object.ptr);
    }
    fn configureJobSetup(_: *Factory, args: qml.Args) !bool {
        const target = try objectArgument(args, 1, error.ExpectedWorkingJobSetupSelection);
        const source = try objectArgument(args, 2, error.ExpectedJobSetupPrintersListModel);
        const machine = qt.QVariant{ .ptr = @ptrCast(args[3].?) };
        const printer = qml.arg(?*anyopaque, args, 4).*;
        const initial = try objectArgument(args, 5, error.ExpectedNativePrintSetting);
        const input = qml.variant(Type.QVariantMap, args[6].?);
        defer input.delete();
        const config = try print_step.Config.parse(input);
        defer config.deinit();
        const filters = qml.variant(Type.QStringList, args[7].?);
        defer filters.delete();
        const state = try @import("state.zig").from(target);
        try state.configure(source, machine, if (printer) |value| .{ .ptr = @ptrCast(value) } else null, initial, config, filters, qml.arg(bool, args, 8).*);
        return true;
    }
    fn refreshSection(_: *Factory, args: qml.Args) !bool {
        const object = try objectArgument(args, 1, error.ExpectedJobSetupSection);
        const section = try @import("section.zig").from(object);
        const members = qml.variant(Type.QVariantList, args[2].?);
        defer members.delete();
        try section.setSteps(members);
        return true;
    }
    fn step(args: qml.Args) !*thickness.Step {
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedLayerThicknessStep;
        return thickness.from(.{ .ptr = @ptrCast(pointer) });
    }
    fn configureThickness(self: *Factory, comptime mode: Mode, args: qml.Args) !?*anyopaque {
        const offset: usize = if (mode == .create) 0 else 1;
        const target: ?*thickness.Step = if (mode == .refresh) try step(args) else null;
        const machine = qt.QVariant{ .ptr = @ptrCast(args[1 + offset].?) };
        const material_value = qml.variant(Type.QString, args[2 + offset].?);
        defer material_value.delete();
        const material = material_value.toString(allocator);
        defer allocator.free(material);
        const incoming = try choices.parseThickness(.{ .ptr = @ptrCast(args[3 + offset].?) });
        const number = qml.arg(i32, args, 4 + offset).*;
        if (target) |value| {
            try value.configure(machine, material, incoming, number);
            return @ptrCast(value.base.object.ptr);
        }
        return @ptrCast((try thickness.create(self.object, machine, material, incoming, number)).base.object.ptr);
    }
    fn selectedThickness(_: *Factory, args: qml.Args) !qt.QVariant {
        const value = (try step(args)).selected() orelse return qt.QVariant.new();
        return switch (value) {
            .adaptive => qt.QVariant.new24("ADAPTIVE"),
            .mm => |number| qt.QVariant.new9(number),
        };
    }
    fn setStepVisibility(_: *Factory, args: qml.Args) !void {
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedJobSetupStep;
        const target = try @import("step.zig").from(.{ .ptr = @ptrCast(pointer) });
        const value = qt.QVariant.new8(qml.arg(bool, args, 2).*);
        defer value.delete();
        try target.set(.visible, value);
    }
    fn configurePrint(self: *Factory, comptime mode: Mode, args: qml.Args) !?*anyopaque {
        const offset: usize = if (mode == .create) 0 else 1;
        const target: ?*print_step.Step = if (mode == .refresh) try printStep(args) else null;
        const identifier = qml.variant(Type.QVariantMap, args[1 + offset].?);
        defer identifier.delete();
        const input = qml.variant(Type.QVariantMap, args[3 + offset].?);
        defer input.delete();
        const config = try print_step.Config.parse(input);
        defer config.deinit();
        const incoming = qml.arg(?*anyopaque, args, 2 + offset).*;
        const number = qml.arg(i32, args, 4 + offset).*;
        if (target) |value| {
            try value.configure(identifier, incoming, config, number, false);
            return @ptrCast(value.base.object.ptr);
        }
        return @ptrCast((try print_step.create(self.object, identifier, incoming, config, number)).base.object.ptr);
    }
    fn printStep(args: qml.Args) !*print_step.Step {
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedPrintSettingsStep;
        return print_step.from(.{ .ptr = @ptrCast(pointer) });
    }
    fn updatedPrintSetting(_: *Factory, args: qml.Args) !?*anyopaque {
        const result = try (try printStep(args)).updatedPrintSetting();
        if (args[0] == null) {
            if (result) |pointer| (qt.QObject{ .ptr = @ptrCast(pointer) }).delete();
            return null;
        }
        return result;
    }
    fn materialObject(self: *Factory, comptime kind: CardKind, args: qml.Args) !qt.QObject {
        const input = qml.variant(Type.QVariantList, args[1].?);
        defer input.delete();
        const presentation = qml.variant(Type.QVariantMap, args[2].?);
        defer presentation.delete();
        const code = qml.variant(Type.QString, args[3].?);
        defer code.delete();
        if (kind == .card)
            return (try @import("material/card.zig").create(self.object, input, presentation, code)).base.object;
        return (try @import("material/group.zig").create(self.object, input, presentation, code)).base.base.object;
    }
    fn materialCode(_: *Factory, args: qml.Args) !qt.QVariant {
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedMaterialCard;
        const object = qt.QObject{ .ptr = @ptrCast(pointer) };
        if (object.inherits("SelectMaterialStep"))
            return (try material_step.from(object)).selected();
        if (object.inherits("MaterialSelectionModel"))
            return (try @import("material/selection.zig").from(object)).selectedCode();
        if (!object.inherits("MaterialCardModel")) return error.ExpectedMaterialCard;
        const card = @import("material/card.zig").Object.from(object);
        return qt.QVariant.new3(card.selected().code);
    }
    fn materialAssets(_: *Factory, args: qml.Args) !qt.QVariant {
        const codes = qml.variant(Type.QStringList, args[1].?);
        defer codes.delete();
        const groups = qml.variant(Type.QStringList, args[2].?);
        defer groups.delete();
        return @import("material/catalog.zig").assets(codes, groups, qml.arg(bool, args, 3).*);
    }
    fn configureMaterial(self: *Factory, comptime mode: Mode, args: qml.Args) !?*anyopaque {
        const offset: usize = if (mode == .create) 0 else 1;
        const target: ?*material_step.Step = if (mode == .refresh) value: {
            const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedSelectMaterialStep;
            break :value try material_step.from(.{ .ptr = @ptrCast(pointer) });
        } else null;
        const machine = qt.QVariant{ .ptr = @ptrCast(args[1 + offset].?) };
        const code = try MaterialIdentity.parse(.{ .ptr = @ptrCast(args[2 + offset].?) });
        defer code.deinit();
        const dental = qml.arg(bool, args, 3 + offset).*;
        const filters = qml.variant(Type.QStringList, args[4 + offset].?);
        defer filters.delete();
        const number = qml.arg(i32, args, 5 + offset).*;
        if (target) |step_value| {
            try step_value.configure(machine, code, dental, filters, number);
            return @ptrCast(step_value.base.object.ptr);
        }
        return @ptrCast((try material_step.create(self.object, machine, code, dental, filters, number)).base.object.ptr);
    }
    fn configurePrinter(self: *Factory, comptime mode: Mode, args: qml.Args) !?*anyopaque {
        const offset: usize = if (mode == .create) 0 else 1;
        const source = qml.arg(?*anyopaque, args, 1 + offset).* orelse return error.ExpectedJobSetupPrintersListModel;
        const machines = qt.QVariant{ .ptr = @ptrCast(args[2 + offset].?) };
        const machine = qt.QVariant{ .ptr = @ptrCast(args[3 + offset].?) };
        const printer = qt.QVariant{ .ptr = @ptrCast(args[4 + offset].?) };
        const number = qml.arg(i32, args, 5 + offset).*;
        if (mode == .refresh) {
            const pointer_value = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedSelectPrinterStep;
            const target = try printer_step.from(.{ .ptr = @ptrCast(pointer_value) });
            try target.configure(.{ .ptr = @ptrCast(source) }, machines, machine, printer, number);
            return @ptrCast(target.base.object.ptr);
        }
        return @ptrCast((try printer_step.create(self.object, .{ .ptr = @ptrCast(source) }, machines, machine, printer, number)).base.object.ptr);
    }
};
