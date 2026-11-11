//! Original desktop owner: input values reset working selections; only the
//! upstream workflow applies the returned native print-setting copy.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const values = @import("native.zig");
const working = @import("state.zig");
const profiles = @import("../print_settings/resolver.zig");
const steps = @import("step.zig");
const sections = @import("section.zig");
const printers = @import("../printers/types.zig");
const cards = @import("card.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
pub const Object = qml.Object(Controller);
pub const Signal = enum(i32) {
    printSettingsRegistryChanged,
    materialRegistryChanged,
    materialSceneKnobsChanged,
    machineTypeChanged,
    printerChanged,
    materialChanged,
    layerThicknessChanged,
    enableMinimizeSeamlineChanged,
    enableJobLabelChanged,
    seamlineSettingChanged,
    timelapseEnabledChanged,
    printSettingChanged,
    titleTextChanged,
    isConfirmButtonEnabledChanged,
    confirmButtonTextChanged,
    presetNameChanged,
    presetTextFieldValueChanged,
    showPresetTextFieldChanged,
    sectionsChanged,
    deviceInfoModelChanged,
    printerListProviderChanged,
    requestDownloadLogs,
    requestDownloadHistory,
    requestUploadDiagnosticPrint,
    requestUpdatePrinter,
    requestDashboardView,
    requestLogin,
    requestOpenPrintSettingsEditor,
    cameraFeedVisibilityChanged,
    snapshotLastImageChanged,
};
const Input = enum { plugin, settings, materials, printer, source, provider, scene };
const Method = enum(i32) {
    onPrintSettingsRegistryChanged,
    onMaterialRegistryChanged,
    onPrinterTypeSelected,
    onPrinterSelected,
    onMaterialSelectionChanged,
    onLayerThicknessSelectionChanged,
    onPrintSettingSelectionChanged,
    onSeamlineSettingSelected,
    onTimelapseEnabledChanged,
    qml_refreshSelectionsIfNeeded,
    qml_getUpdatedPrintSetting,
    qml_saveJobSetupSelections,
    qml_bp2Optimized,
    requestShowFullScreenCameraView,
    requestHideFullScreenCameraView,
    selectionsChanged,
    inputDestroyed,
    sourceSceneChanged,
};
const Field = enum(i32) {
    pluginManager,
    printSettingsRegistry,
    materialRegistry,
    printer,
    materialSceneKnobs,
    enableMinimizeSeamline,
    enableJobLabel,
    timelapseEnabled,
    titleText,
    isConfirmButtonEnabled,
    confirmButtonText,
    presetTextFieldValue,
    showPresetTextField,
    shouldClearSupports,
    stepList,
    topLevelSteps,
    sectionList,
    machineTypeForScene,
    materialCode,
    materialNameWithVersion,
    layerThickness,
    seamlineSetting,
    printSettingName,
    printSetting,
    showCameraFeedDropdown,
    showFullScreenCameraFeed,
    snapShotMode,
    isRtspVideoFeed,
    cameraImageAspectRatio,
    snapshotLastImage,
    printerListModelForPrinterTypeSelector,
    deviceInfoModel,
    printerListProvider,
};
const specs = [_]std.meta.Tuple(&.{ [:0]const u8, bool, ?Signal }){
    .{ "PreForm::PreFormPluginManager::PluginManager*", true, null },
    .{ "PreForm::PrintSettings::PrintSettingsRegistry*", true, Signal.printSettingsRegistryChanged },
    .{ "PreForm::PrintSettings::I_MaterialRegistry*", true, Signal.materialRegistryChanged },
    .{ "QObject*", true, Signal.printerChanged },
    .{ "knobs::Material_Scene*", true, Signal.materialSceneKnobsChanged },
    .{ "bool", true, Signal.enableMinimizeSeamlineChanged },
    .{ "bool", true, Signal.enableJobLabelChanged },
    .{ "bool", true, Signal.timelapseEnabledChanged },
    .{ "QString", false, Signal.titleTextChanged },
    .{ "bool", false, Signal.isConfirmButtonEnabledChanged },
    .{ "QString", false, Signal.confirmButtonTextChanged },
    .{ "QString", true, Signal.presetTextFieldValueChanged },
    .{ "bool", false, Signal.showPresetTextFieldChanged },
    .{ "bool", false, null },
    .{ "QVariantList", false, null },
    .{ "QVariantList", false, Signal.sectionsChanged },
    .{ "QVariantList", false, Signal.sectionsChanged },
    .{ "PreForm::MachineTypeModel", false, Signal.machineTypeChanged },
    .{ "QString", false, Signal.materialChanged },
    .{ "QString", false, Signal.materialChanged },
    .{ "QString", false, Signal.layerThicknessChanged },
    .{ "QString", false, Signal.seamlineSettingChanged },
    .{ "QString", false, Signal.printSettingChanged },
    .{ "PreForm::PrintSettings::QmlPrintSetting*", false, Signal.printSettingChanged },
    .{ "bool", false, Signal.cameraFeedVisibilityChanged },
    .{ "bool", false, Signal.cameraFeedVisibilityChanged },
    .{ "bool", false, Signal.cameraFeedVisibilityChanged },
    .{ "bool", false, Signal.cameraFeedVisibilityChanged },
    .{ "double", false, Signal.cameraFeedVisibilityChanged },
    .{ "QImage", true, Signal.snapshotLastImageChanged },
    .{ "PreForm::UI::ListModels::JobSetupPrintersListModel*", true, null },
    .{ @import("device/info.zig").Model.pointer_name, false, Signal.deviceInfoModelChanged },
    .{ "PreForm::Printer::I_PrinterListProvider*", true, Signal.printerListProviderChanged },
};
const Weak = struct {
    object: qt.QObject = .{ .ptr = null },
    connection: ?qt.QMetaObject__Connection = null,
    fn disconnect(self: *Weak) void {
        if (self.connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.connection = null;
    }
};
const cached_fields = [_]Field{ .printer, .machineTypeForScene, .materialCode, .materialNameWithVersion, .layerThickness, .seamlineSetting, .printSettingName, .isConfirmButtonEnabled, .enableMinimizeSeamline, .enableJobLabel, .timelapseEnabled, .showCameraFeedDropdown, .showFullScreenCameraFeed, .snapShotMode, .isRtspVideoFeed, .cameraImageAspectRatio };

pub const PresentationField = enum { titleText, confirmButtonText, presetTextFieldValue, showPresetTextField, stepList };
/// The original virtual surface. Derived QObject state embeds Controller first.
pub const Extension = struct {
    read: *const fn (*Controller, PresentationField) anyerror!qt.QVariant,
    set_preset_text: *const fn (*Controller, qt.QVariant) anyerror!void,
    save: *const fn (*Controller) anyerror!void,
};

pub fn register() !void {
    const library = try native_context.library();
    const registry = @import("server_registry");
    // These pointer descriptors are otherwise registered lazily by SDK
    // properties, after Qt has already cached this controller's property types.
    inline for (.{ registry.objects.material_scene, registry.objects.printer_provider }) |object| {
        if (object.pointer_meta_type == 0 or @import("../qt/abi.zig").preform_register_meta_type(library.pointer(*const anyopaque, object.pointer_meta_type)) <= 0)
            return error.JobSetupInputTypeRegistrationFailed;
    }
    try Object.register("UI.JobSetup", "JobSetupController");
}
fn pointer(type_name: [:0]const u8, object: ?qt.QObject) qt.QVariant {
    const meta = qt.QMetaType.fromName(type_name);
    defer meta.delete();
    var address = if (object) |value| value.ptr else null;
    return qt.QVariant.new44(meta, @ptrCast(&address));
}
fn objectList(objects: []const qt.QObject) !qt.QVariant {
    const list = try allocator.alloc(qt.QVariant, objects.len);
    defer allocator.free(list);
    for (objects, list) |object, *value| value.* = pointer("QObject*", object);
    defer for (list) |value| value.delete();
    return qt.QVariant.new20(list);
}
fn same(first: qt.QVariant, second: qt.QVariant) bool {
    if (first.typeId() != second.typeId()) return false;
    const meta = first.metaType();
    defer meta.delete();
    return meta.equals(first.constData(), second.constData());
}
fn disconnect(connection: *?qt.QMetaObject__Connection) void {
    if (connection.*) |value| {
        _ = qt.QObject.disconnect5(value);
        value.delete();
    }
    connection.* = null;
}

pub const Controller = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::JobSetupController";
    object: qt.QObject,
    state: ?*working.State = null,
    extension: ?*const Extension = null,
    dental: bool = false,
    inputs: [std.enums.values(Input).len]Weak = @splat(.{}),
    scene: ?qt.QObject = null,
    scene_connection: ?qt.QMetaObject__Connection = null,
    connections: [4]?qt.QMetaObject__Connection = @splat(null),
    settings: qt.QSettings,
    image: qt.QVariant,
    download_url: qt.QVariant,
    cache: [cached_fields.len]qt.QVariant,
    previous_profile: ?qt.QObject = null,
    section_models: [2]?*sections.Section = @splat(null),
    top_level: qt.QVariant,
    grouped: qt.QVariant,
    minimize: bool = false,
    job_label: bool = false,
    timelapse: bool = false,
    fullscreen: bool = false,
    updating: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const method = builder.addSignal(@tagName(signal) ++ if (signal == .requestDashboardView) "(QString)" else "()");
            method.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ if (method == .inputDestroyed) "(QObject*)" else "()";
            const item = switch (method) {
                .qml_getUpdatedPrintSetting => builder.addMethod2(signature, "PreForm::PrintSettings::QmlPrintSetting*"),
                .qml_bp2Optimized => builder.addMethod2(signature, "bool"),
                .qml_refreshSelectionsIfNeeded, .qml_saveJobSetupSelections, .requestShowFullScreenCameraView, .requestHideFullScreenCameraView => builder.addMethod2(signature, "void"),
                else => builder.addSlot(signature),
            };
            switch (method) {
                .onPrintSettingsRegistryChanged, .onMaterialRegistryChanged, .onPrinterTypeSelected, .onPrinterSelected, .onMaterialSelectionChanged, .onLayerThicknessSelectionChanged, .onPrintSettingSelectionChanged, .onSeamlineSettingSelected, .onTimelapseEnabledChanged, .requestShowFullScreenCameraView, .requestHideFullScreenCameraView => item.setAccess(qt.qmetaobject_enums.Access.Protected),
                .inputDestroyed, .sourceSceneChanged, .selectionsChanged => item.setAccess(qt.qmetaobject_enums.Access.Private),
                else => {},
            }
            if (method == .qml_getUpdatedPrintSetting or method == .qml_bp2Optimized) item.setConst();
            item.delete();
        }
        inline for (std.enums.values(Field), specs) |field, spec| {
            const meta = qt.QMetaType.fromName(spec[0]);
            defer meta.delete();
            const property = builder.addProperty4(@tagName(field), spec[0], meta, if (spec[2]) |signal| @intFromEnum(signal) else -1);
            property.setReadable(true);
            property.setWritable(spec[1]);
            property.setStdCppSet(switch (field) {
                .printer, .materialSceneKnobs, .enableMinimizeSeamline, .enableJobLabel, .timelapseEnabled, .presetTextFieldValue, .printerListModelForPrinterTypeSelector => true,
                else => false,
            });
            property.setEnumOrFlag(switch (field) {
                .pluginManager, .printSettingsRegistry, .materialRegistry, .materialSceneKnobs, .stepList, .topLevelSteps, .sectionList, .machineTypeForScene, .printSetting, .snapshotLastImage, .printerListModelForPrinterTypeSelector, .deviceInfoModel, .printerListProvider => true,
                else => false,
            });
            property.setDesignable(true);
            property.setStored(true);
            property.setConstant(field == .stepList);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        errdefer allocator.destroy(self);
        try self.initialize(object);
        return self;
    }
    /// Initialize at the final address: callbacks and derived controllers keep
    /// pointers to this state for the lifetime of the owning QObject.
    pub fn initialize(self: *Controller, object: qt.QObject) !void {
        const image_type = qt.QMetaType.new4(Type.QImage);
        defer image_type.delete();
        const url = qt.QUrl.new();
        defer url.delete();
        self.* = .{
            .object = object,
            .settings = qt.QSettings.new14(object),
            .image = qt.QVariant.new2(image_type),
            .download_url = qml.variant(Type.QUrl, @ptrCast(url.ptr)),
            .cache = undefined,
            .top_level = qt.QVariant.new20(&.{}),
            .grouped = qt.QVariant.new20(&.{}),
        };
        inline for (cached_fields, 0..) |field, index| {
            const meta = qt.QMetaType.fromName(specs[@intFromEnum(field)][0]);
            defer meta.delete();
            self.cache[index] = qt.QVariant.new2(meta);
        }
        errdefer self.release();
        self.settings.beginGroup("JobSetup");
        self.state = try working.createEmpty(object);
        const version = try values.upstreamVersion();
        defer version.delete();
        const text = version.toString(allocator);
        defer allocator.free(text);
        const environment = qt.QProcessEnvironment.systemEnvironment();
        defer environment.delete();
        const base = environment.value2(allocator, "PREFORM_ENV_DASHBOARD_BASE_URL", "https://dashboard.formlabs.com/");
        defer allocator.free(base);
        const route = try std.fmt.allocPrint(allocator, "{s}#colorable-resin/FLGPCO05/{s}", .{ base, text });
        defer allocator.free(route);
        const target = qt.QUrl.new3(route);
        defer target.delete();
        self.download_url.delete();
        self.download_url = qml.variant(Type.QUrl, @ptrCast(target.ptr));
    }
    pub fn ready(self: *Controller) !void {
        try self.state.?.setController(self.object);
        self.connections = .{
            qt.QObject.connect(self.state.?.object, "2selectionsChanged()", self.object, "1selectionsChanged()"),
            qt.QObject.connect(self.state.?.object, "2requestLogin()", self.object, "2requestLogin()"),
            qt.QObject.connect(self.state.?.object, "2requestDashboardView(QString)", self.object, "2requestDashboardView(QString)"),
            qt.QObject.connect(self.state.?.object, "2requestOpenPrintSettingsEditor()", self.object, "2requestOpenPrintSettingsEditor()"),
        };
        try self.updateSections();
    }
    pub fn release(self: *Controller) void {
        for (&self.inputs) |*entry| entry.disconnect();
        disconnect(&self.scene_connection);
        for (&self.connections) |*entry| disconnect(entry);
        if (self.scene) |scene| scene.delete();
        if (self.previous_profile) |profile| profile.delete();
        for (self.cache) |value| value.delete();
        self.image.delete();
        self.download_url.delete();
        self.top_level.delete();
        self.grouped.delete();
        self.settings.delete();
    }
    pub fn deinit(self: *Controller) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn input(self: *Controller, name: Input) ?qt.QObject {
        const value = self.inputs[@intFromEnum(name)].object;
        return if (value.ptr != null) value else null;
    }
    fn setInput(self: *Controller, name: Input, value: ?qt.QObject) !void {
        const entry = &self.inputs[@intFromEnum(name)];
        const address = if (value) |object| object.ptr else null;
        if (entry.object.ptr == address) {
            if (name == .scene) try self.captureScene();
            // A step can change the current selection without changing the
            // borrowed input; a repeated printer write must reach that step.
            if (name == .printer) try self.updatePrinter(value);
            return;
        }
        if (value) |object| {
            const expected = switch (name) {
                .plugin => "PreForm::PreFormPluginManager::PluginManager",
                .settings => "PreForm::PrintSettings::PrintSettingsRegistry",
                .materials => "PreForm::PrintSettings::I_MaterialRegistry",
                .printer => "PreForm::Printer::I_Printer",
                .source => "PreForm::UI::ListModels::JobSetupPrintersListModel",
                .provider => "PreForm::Printer::I_PrinterListProvider",
                .scene => "knobs::Material_Scene",
            };
            if (!object.inherits(expected)) return error.UnexpectedJobSetupInput;
        }
        entry.disconnect();
        entry.object = .{ .ptr = address };
        if (value) |object| entry.connection = qt.QObject.connect(object, "2destroyed(QObject*)", self.object, "1inputDestroyed(QObject*)");
        switch (name) {
            .scene => {
                disconnect(&self.scene_connection);
                if (value) |object| self.scene_connection = qt.QObject.connect(object, "2changed()", self.object, "1sourceSceneChanged()");
                try self.captureScene();
            },
            .printer => try self.updatePrinter(value),
            else => {
                if (name == .settings) self.emit(.printSettingsRegistryChanged);
                if (name == .materials) self.emit(.materialRegistryChanged);
                if (name == .provider) {
                    self.emit(.printerListProviderChanged);
                    self.emit(.deviceInfoModelChanged);
                }
                try self.reset();
            },
        }
    }
    fn updatePrinter(self: *Controller, value: ?qt.QObject) !void {
        if (!self.state.?.isReady()) return self.reset();
        const argument = pointer("QObject*", value);
        defer argument.delete();
        if (!self.state.?.printer_step.?.base.object.setProperty("selectedPrinter", argument)) return error.JobSetupPrinterAssignmentFailed;
    }
    fn captureScene(self: *Controller) !void {
        const source = self.input(.scene) orelse return;
        const next = try values.copyScene(source);
        var committed = false;
        errdefer if (!committed) next.delete();
        if (self.scene) |previous| {
            if (try values.equal(.scene, previous, next)) {
                next.delete();
                return;
            }
            previous.delete();
        }
        self.scene = next;
        committed = true;
        self.emit(.materialSceneKnobsChanged);
        try self.reset();
    }
    pub fn config(self: *Controller) @import("print/step.zig").Config {
        const fallback = qt.QVariant.new8(true);
        defer fallback.delete();
        const bp2 = self.settings.value("bp2Optimized", fallback);
        defer bp2.delete();
        return .{
            .seamline_supported = false,
            .minimize_seamline = self.minimize,
            .job_label_supported = false,
            .job_label_enabled = self.job_label,
            .bp2_supported = false,
            .bp2_optimized = bp2.toBool(),
            .timelapse_supported = false,
            .timelapse_enabled = self.timelapse,
            // Legacy-template description counting remains a tracked parity gap.
            .show_descriptions = true,
            .download_url = qt.QVariant.new3(self.download_url),
        };
    }
    pub fn reset(self: *Controller) !void {
        if (self.updating) return;
        const scene = self.scene orelse return;
        const source = self.input(.source) orelse return;
        if (self.input(.plugin) == null or self.input(.settings) == null or self.input(.materials) == null) return;
        self.updating = true;
        defer self.updating = false;
        const id = scene.property("identifier_machineTypeId");
        defer id.delete();
        const id_text = id.toString(allocator);
        defer allocator.free(id_text);
        const ids = qt.QVariant.new25(allocator, &.{id_text});
        defer ids.delete();
        const machines = try qml.invoke(self.input(.plugin).?, "qml_MachineTypeModelsFromMachineTypeIds(QStringList)", &.{ids});
        defer machines.delete();
        const choices = machines.toList(allocator);
        defer allocator.free(choices);
        defer for (choices) |choice| choice.delete();
        if (choices.len != 1) return error.JobSetupSceneMachineUnavailable;
        const code = scene.property("identifier_materialCode");
        defer code.delete();
        const name = scene.property("identifier_materialName");
        defer name.delete();
        const adaptive = scene.property("adaptiveSlice_selected");
        defer adaptive.delete();
        const layer = scene.property("identifier_layerThickness_mm");
        defer layer.delete();
        const thickness: cards.Thickness = if (adaptive.toBool()) .adaptive else .{ .mm = layer.toDouble() };
        const initial = try values.sceneProfile(scene);
        defer if (initial) |profile| profile.delete();
        const options = self.config();
        defer options.deinit();
        const filters = qt.QVariant.new25(allocator, &.{});
        defer filters.delete();
        try self.state.?.configureInput(source, choices[0], self.input(.printer), initial, .{ .code = code, .name = name }, thickness, options, filters, self.dental);
        try self.changed();
    }
    /// A preset supplies a profile and machine while retaining the current
    /// printer when the printer step can reconcile it with that machine.
    pub fn selectProfile(self: *Controller, machine: qt.QVariant, profile: qt.QObject, bp2: bool) !bool {
        const source = self.input(.source) orelse return false;
        if (self.input(.plugin) == null or self.input(.settings) == null or self.input(.materials) == null) return false;
        const current = if (self.state.?.isReady()) try self.state.?.selectedPrinter() else self.input(.printer);
        const selected = compatible: {
            const printer = current orelse break :compatible null;
            const cloud = printer.property("isCloudQueue");
            defer cloud.delete();
            if (cloud.toBool()) break :compatible current;
            const actual = printer.property("machineTypeModel");
            defer actual.delete();
            const from = try printers.nameForMachine(actual);
            defer from.delete();
            const to = try printers.nameForMachine(machine);
            defer to.delete();
            break :compatible if (same(from, to)) current else null;
        };
        var options = self.config();
        defer options.deinit();
        options.bp2_optimized = bp2;
        const filters = qt.QVariant.new25(allocator, &.{});
        defer filters.delete();
        self.updating = true;
        defer self.updating = false;
        try self.state.?.configure(source, machine, selected, profile, options, filters, self.dental);
        try self.changed();
        return true;
    }
    fn camera(self: *Controller) !printers.CameraPolicy {
        var policy = printers.CameraPolicy{ .stream_available = false, .snapshot_mode = false, .rtsp = false, .aspect_ratio = 0 };
        if (!self.state.?.isReady()) return policy;
        const printer = try self.state.?.selectedPrinter() orelse return policy;
        const virtual = printer.property("isVirtual");
        defer virtual.delete();
        const queue = printer.property("isCloudQueue");
        defer queue.delete();
        if (virtual.toBool() or queue.toBool()) return policy;
        const machine = self.state.?.printer_step.?.machine();
        defer machine.delete();
        policy = try printers.cameraPolicy(machine);
        return policy;
    }
    pub fn changed(self: *Controller) !void {
        if (!self.state.?.isReady()) return;
        const options = self.state.?.print_step.?.config.?;
        self.minimize = options.minimize_seamline;
        self.job_label = options.job_label_enabled;
        self.timelapse = options.timelapse_enabled;
        var notifications: [std.enums.values(Signal).len]bool = @splat(false);
        inline for (cached_fields, 0..) |field, index| {
            const next = try self.read(field);
            defer next.delete();
            if (!same(self.cache[index], next)) {
                self.cache[index].swap(next);
                if (specs[@intFromEnum(field)][2]) |signal| notifications[@intFromEnum(signal)] = true;
                if (field == .printer) notifications[@intFromEnum(Signal.deviceInfoModelChanged)] = true;
            }
        }
        const profile = self.state.?.profile();
        var equal = profile == null and self.previous_profile == null;
        if (profile) |current| if (self.previous_profile) |previous| {
            equal = try (cards.Choice{ .profile = current }).eql(.{ .profile = previous });
        };
        if (!equal) {
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const next = if (profile) |current| try profiles.cloneProfile(@ptrCast(current.ptr), diagnostic) else null;
            if (self.previous_profile) |previous| previous.delete();
            self.previous_profile = if (next) |address| .{ .ptr = @ptrCast(address) } else null;
            notifications[@intFromEnum(Signal.printSettingChanged)] = true;
        }
        try self.updateSections();
        inline for (std.enums.values(Signal)) |signal| if (notifications[@intFromEnum(signal)]) self.emit(signal);
    }
    pub fn updateSections(self: *Controller) !void {
        const vector = try self.read(.stepList);
        defer vector.delete();
        const objects = vector.toList(allocator);
        defer allocator.free(objects);
        defer for (objects) |value| value.delete();
        var groups: [3]std.ArrayList(qt.QObject) = @splat(.empty);
        var visible_sections: [3]bool = @splat(false);
        var number: i32 = 1;
        defer for (&groups) |*group| group.deinit(allocator);
        for (objects) |value| {
            const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.ExpectedJobSetupStep;
            const object = qt.QObject{ .ptr = @ptrCast(address) };
            const step = try steps.from(object);
            const category = step.values[@intFromEnum(steps.Field.section)].toInt();
            if (category < 0 or category >= groups.len) return error.UnexpectedJobSetupSection;
            if (step.values[@intFromEnum(steps.Field.visible)].toBool()) {
                visible_sections[@intCast(category)] = true;
                const value_number = qt.QVariant.new4(number);
                defer value_number.delete();
                try step.set(.number, value_number);
                number += 1;
            }
            try groups[@intCast(category)].append(allocator, object);
        }
        const grouping = visible_sections[1] and visible_sections[2];
        const next_top = if (grouping) try objectList(groups[0].items) else qt.QVariant.new3(vector);
        defer next_top.delete();
        var section_objects: std.ArrayList(qt.QObject) = .empty;
        defer section_objects.deinit(allocator);
        if (grouping) for (self.section_models[0..], 0..) |entry, index| {
            const members = try objectList(groups[index + 1].items);
            defer members.delete();
            const section = entry orelse create: {
                const title = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::JobSetupController", if (index == 0) "Global Settings" else "Model Settings");
                defer allocator.free(title);
                const text = qt.QVariant.new24(title);
                defer text.delete();
                self.section_models[index] = try sections.create(self.object, text, members);
                break :create self.section_models[index].?;
            };
            try section.setSteps(members);
            try section_objects.append(allocator, section.object);
        };
        const next_groups = try objectList(section_objects.items);
        defer next_groups.delete();
        if (!same(self.top_level, next_top) or !same(self.grouped, next_groups)) {
            self.top_level.swap(next_top);
            self.grouped.swap(next_groups);
            self.emit(.sectionsChanged);
        }
    }
    fn supportCompatibility(self: *Controller) !bool {
        const source = self.scene orelse return true;
        const initial = try values.sceneProfile(source) orelse return true;
        defer initial.delete();
        const selected = self.state.?.profile() orelse return true;
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const left = try profiles.profileSupportKnobs(@ptrCast(initial.ptr), diagnostic) orelse return error.JobSetupSupportComparisonUnavailable;
        const left_object = qt.QObject{ .ptr = @ptrCast(left) };
        defer left_object.delete();
        const right = try profiles.profileSupportKnobs(@ptrCast(selected.ptr), diagnostic) orelse return error.JobSetupSupportComparisonUnavailable;
        const right_object = qt.QObject{ .ptr = @ptrCast(right) };
        defer right_object.delete();
        // The recovered getter returns equality. Its workflow owns the choice
        // to regenerate or preserve geometry; retain that original polarity.
        return values.equal(.supports, left_object, right_object);
    }
    fn read(self: *Controller, field: Field) !qt.QVariant {
        if (self.extension) |extension| switch (field) {
            .titleText => return extension.read(self, .titleText),
            .confirmButtonText => return extension.read(self, .confirmButtonText),
            .presetTextFieldValue => return extension.read(self, .presetTextFieldValue),
            .showPresetTextField => return extension.read(self, .showPresetTextField),
            .stepList => return extension.read(self, .stepList),
            else => {},
        };
        switch (field) {
            .pluginManager, .printSettingsRegistry, .materialRegistry, .printerListModelForPrinterTypeSelector, .printerListProvider => {
                const input_name: Input = switch (field) {
                    .pluginManager => .plugin,
                    .printSettingsRegistry => .settings,
                    .materialRegistry => .materials,
                    .printerListModelForPrinterTypeSelector => .source,
                    else => .provider,
                };
                inline for (std.enums.values(Field), specs) |name, spec| if (field == name) return pointer(spec[0], self.input(input_name));
                unreachable;
            },
            .materialSceneKnobs => {
                const copy = if (self.scene) |scene| try values.copyScene(scene) else null;
                if (copy) |object| qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                return pointer("knobs::Material_Scene*", copy);
            },
            .titleText => return qt.QVariant.new24(""),
            .confirmButtonText => {
                const text = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::JobSetupController", "Apply");
                defer allocator.free(text);
                return qt.QVariant.new24(text);
            },
            .presetTextFieldValue => return qt.QVariant.new24(""),
            .showPresetTextField => return qt.QVariant.new8(false),
            .stepList => return self.state.?.stepList(),
            .topLevelSteps => return qt.QVariant.new3(self.top_level),
            .sectionList => return qt.QVariant.new3(self.grouped),
            .snapshotLastImage => return qt.QVariant.new3(self.image),
            .enableMinimizeSeamline => return qt.QVariant.new8(self.minimize),
            .enableJobLabel => return qt.QVariant.new8(self.job_label),
            .timelapseEnabled => return qt.QVariant.new8(self.timelapse),
            .shouldClearSupports => return qt.QVariant.new8(try self.supportCompatibility()),
            .deviceInfoModel => {
                const selected = if (self.state.?.isReady()) try self.state.?.selectedPrinter() else null;
                const provider = self.input(.provider);
                const object = if (selected != null and provider != null) create: {
                    const cloud = selected.?.property("isCloudQueue");
                    defer cloud.delete();
                    break :create if (cloud.toBool()) (try @import("device/fleet.zig").create(self.object, provider.?, selected.?)).base.object else (try @import("device/core.zig").create(self.object, provider.?, selected.?)).base.object;
                } else (try @import("device/empty.zig").create(self.object)).base.object;
                return pointer(@import("device/info.zig").Model.pointer_name, object);
            },
            .showCameraFeedDropdown, .showFullScreenCameraFeed, .snapShotMode, .isRtspVideoFeed, .cameraImageAspectRatio => {
                const policy = try self.camera();
                return switch (field) {
                    .showCameraFeedDropdown => qt.QVariant.new8(policy.stream_available),
                    .showFullScreenCameraFeed => qt.QVariant.new8(policy.stream_available and self.fullscreen),
                    .snapShotMode => qt.QVariant.new8(policy.snapshot_mode),
                    .isRtspVideoFeed => qt.QVariant.new8(policy.rtsp),
                    else => qt.QVariant.new9(policy.aspect_ratio),
                };
            },
            else => {
                if (self.state.?.isReady()) return self.state.?.object.property(@tagName(field));
                inline for (std.enums.values(Field), specs) |name, spec| if (field == name) {
                    const meta = qt.QMetaType.fromName(spec[0]);
                    defer meta.delete();
                    return qt.QVariant.new2(meta);
                };
                unreachable;
            },
        }
    }
    fn write(self: *Controller, field: Field, args: qml.Args) !void {
        switch (field) {
            .pluginManager, .printSettingsRegistry, .materialRegistry, .printer, .materialSceneKnobs, .printerListModelForPrinterTypeSelector, .printerListProvider => {
                const input_name: Input = switch (field) {
                    .pluginManager => .plugin,
                    .printSettingsRegistry => .settings,
                    .materialRegistry => .materials,
                    .printer => .printer,
                    .materialSceneKnobs => .scene,
                    .printerListModelForPrinterTypeSelector => .source,
                    else => .provider,
                };
                const address = qml.arg(?*anyopaque, args, 0).*;
                try self.setInput(input_name, if (address) |value| .{ .ptr = @ptrCast(value) } else null);
            },
            // The original generic virtual setter is inert. The dental
            // controller provides the editable preset-name implementation.
            .presetTextFieldValue => if (self.extension) |extension| {
                const value = qml.variant(Type.QString, args[0].?);
                defer value.delete();
                try extension.set_preset_text(self, value);
            },
            .snapshotLastImage => {
                const value = qml.variant(Type.QImage, args[0].?);
                defer value.delete();
                if (!same(self.image, value)) {
                    self.image.swap(value);
                    self.emit(.snapshotLastImageChanged);
                }
            },
            .enableMinimizeSeamline, .enableJobLabel, .timelapseEnabled => {
                const enabled = qml.arg(bool, args, 0).*;
                const location = switch (field) {
                    .enableMinimizeSeamline => &self.minimize,
                    .enableJobLabel => &self.job_label,
                    else => &self.timelapse,
                };
                if (location.* == enabled) return;
                location.* = enabled;
                if (self.state.?.isReady()) {
                    const step = self.state.?.print_step.?;
                    if (field == .enableMinimizeSeamline) {
                        const model = step.seamline_model.?;
                        for (model.cards.items) |card| if (card.choice) |choice| if (choice == .seamline and (choice.seamline == .minimize) == enabled) {
                            const argument = pointer(@import("card.zig").Card.pointer_name, card.object);
                            defer argument.delete();
                            const result = try qml.invoke(model.object, "qml_selectCard(" ++ @import("card.zig").Card.pointer_name ++ ")", &.{argument});
                            result.delete();
                            break;
                        };
                    } else {
                        const argument = qt.QVariant.new8(enabled);
                        defer argument.delete();
                        if (!step.base.object.setProperty(if (field == .enableJobLabel) "jobLabelEnabled" else "timelapseEnabled", argument)) return error.JobSetupOptionAssignmentFailed;
                    }
                    try self.changed();
                } else self.emit(switch (field) {
                    .enableMinimizeSeamline => .enableMinimizeSeamlineChanged,
                    .enableJobLabel => .enableJobLabelChanged,
                    else => .timelapseEnabledChanged,
                });
            },
            else => {},
        }
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const field = std.enums.fromInt(Field, index) orelse return;
            const value = try self.read(field);
            defer value.delete();
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            try self.write(std.enums.fromInt(Field, index) orelse return, args);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                Object.emit(self.object, index, args[0..if (signal == .requestDashboardView) 2 else 1]);
                return;
            }
            switch (std.enums.fromInt(Method, index - @as(i32, @intCast(std.enums.values(Signal).len))) orelse return) {
                .qml_getUpdatedPrintSetting => {
                    const result = if (self.state.?.isReady()) try self.state.?.updatedPrintSetting() else null;
                    if (args[0] != null) {
                        qml.arg(?*anyopaque, args, 0).* = result;
                        if (result) |address| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(address) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                    } else if (result) |address| (qt.QObject{ .ptr = @ptrCast(address) }).delete();
                },
                .qml_refreshSelectionsIfNeeded => if (self.state.?.isReady()) try self.state.?.refresh() else try self.reset(),
                .qml_bp2Optimized => qml.arg(bool, args, 0).* = self.state.?.isReady() and self.state.?.print_step.?.config.?.bp2_supported and self.state.?.print_step.?.config.?.bp2_optimized,
                .qml_saveJobSetupSelections => if (self.extension) |extension| try extension.save(self) else try self.saveSelections(),
                .requestShowFullScreenCameraView, .requestHideFullScreenCameraView => |method| {
                    const enabled = method == .requestShowFullScreenCameraView;
                    if (self.fullscreen != enabled) {
                        self.fullscreen = enabled;
                        self.emit(.cameraFeedVisibilityChanged);
                    }
                },
                .inputDestroyed => {
                    const address = qml.arg(?*anyopaque, args, 1).*;
                    for (&self.inputs) |*entry| if (@as(?*anyopaque, @ptrCast(entry.object.ptr)) == address) {
                        entry.disconnect();
                        entry.object.ptr = null;
                    };
                    self.emit(.deviceInfoModelChanged);
                },
                .sourceSceneChanged => try self.captureScene(),
                .selectionsChanged => if (!self.updating) try self.changed(),
                .onPrintSettingsRegistryChanged, .onMaterialRegistryChanged => if (self.state.?.isReady()) try self.state.?.refresh() else try self.reset(),
                else => |method| if (self.state.?.isReady() and !self.state.?.updating) {
                    const signature = switch (method) {
                        .onPrinterTypeSelected, .onPrinterSelected => "printerSelected()",
                        .onMaterialSelectionChanged => "materialSelected()",
                        .onLayerThicknessSelectionChanged => "thicknessSelected()",
                        .onPrintSettingSelectionChanged => "printSelected()",
                        .onSeamlineSettingSelected, .onTimelapseEnabledChanged => "optionsChanged()",
                        else => unreachable,
                    };
                    const result = try qml.invoke(self.state.?.object, signature, &.{});
                    result.delete();
                },
            }
        }
    }
    pub fn saveSelections(self: *Controller) !void {
        if (!self.state.?.isReady()) return;
        const value = qt.QVariant.new8(self.state.?.print_step.?.config.?.bp2_optimized);
        defer value.delete();
        self.settings.setValue("bp2Optimized", value);
        self.settings.sync();
    }
};
