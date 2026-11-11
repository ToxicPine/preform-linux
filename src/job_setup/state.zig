//! Controller-owned working selections. Changes stay separate from the project
//! until the upstream workflow applies the copied, updated print setting.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const printer = @import("printer/step.zig");
const material = @import("material/step.zig");
const thickness = @import("thickness_step.zig");
const print = @import("print/step.zig");
const cards = @import("card.zig");
const profiles = @import("../print_settings/resolver.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(State);
const Start = enum { material, thickness, print };
const Field = enum(i32) { stepList, printer, machineTypeForScene, materialCode, materialNameWithVersion, layerThickness, seamlineSetting, printSettingName, printSetting, isConfirmButtonEnabled };
const Method = enum(i32) { selectionsChanged, requestLogin, requestDashboardView, requestOpenPrintSettingsEditor, refresh, updatedPrintSetting, printerSelected, materialSelected, thicknessSelected, printSelected, optionsChanged };
const fields = .{
    .{ "stepList", "QVariantList" },
    .{ "printer", "QObject*" },
    .{ "machineTypeForScene", "PreForm::MachineTypeModel" },
    .{ "materialCode", "QString" },
    .{ "materialNameWithVersion", "QString" },
    .{ "layerThickness", "QString" },
    .{ "seamlineSetting", "QString" },
    .{ "printSettingName", "QString" },
    .{ "printSetting", "PreForm::PrintSettings::QmlPrintSetting*" },
    .{ "isConfirmButtonEnabled", "bool" },
};

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "WorkingJobSetupSelection");
}
pub fn from(object: qt.QObject) !*State {
    if (!object.inherits("WorkingJobSetupSelection")) return error.ExpectedWorkingJobSetupSelection;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, source: qt.QObject, selected_printer: qt.QObject, initial: qt.QObject, config: print.Config, filters: qt.QVariant, dental: bool) !*State {
    const machine = selected_printer.property("machineTypeModel");
    defer machine.delete();
    return createForScene(parent, source, machine, selected_printer, initial, config, filters, dental);
}

pub fn createForScene(parent: qt.QObject, source: qt.QObject, machine: qt.QVariant, selected_printer: ?qt.QObject, initial: qt.QObject, config: print.Config, filters: qt.QVariant, dental: bool) !*State {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(source, machine, selected_printer, initial, config, filters, dental);
    return self;
}

/// The controller's step identities exist before QML writes its input bindings.
pub fn createEmpty(parent: qt.QObject) !*State {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    self.printer_step = qml.Object(printer.Step).from(try qml.Object(printer.Step).create(object));
    self.material_step = qml.Object(material.Step).from(try qml.Object(material.Step).create(object));
    self.thickness_step = qml.Object(thickness.Step).from(try qml.Object(thickness.Step).create(object));
    self.print_step = qml.Object(print.Step).from(try qml.Object(print.Step).create(object));
    try self.connectSteps();
    return self;
}

pub const State = struct {
    object: qt.QObject,
    printer_step: ?*printer.Step = null,
    material_step: ?*material.Step = null,
    thickness_step: ?*thickness.Step = null,
    print_step: ?*print.Step = null,
    filters: qt.QVariant,
    dental: bool = false,
    updating: bool = false,
    connections: std.ArrayList(qt.QMetaObject__Connection) = .empty,
    // The parent controller outlives its working state. Independent state
    // objects keep handling their own selections without a controller.
    controller: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "selectionsChanged()", "requestLogin()", "requestDashboardView(QString)", "requestOpenPrintSettingsEditor()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ .{ "refresh()", "void" }, .{ "updatedPrintSetting()", "QObject*" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        inline for (.{ "printerSelected()", "materialSelected()", "thicknessSelected()", "printSelected()", "optionsChanged()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.setAccess(qt.qmetaobject_enums.Access.Private);
            slot.delete();
        }
        inline for (fields, 0..) |field, index| {
            const meta = qt.QMetaType.fromName(field[1]);
            defer meta.delete();
            const property = builder.addProperty4(field[0], field[1], meta, if (index == 0) -1 else 0);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(index == 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*State {
        const self = try allocator.create(State);
        self.* = .{ .object = object, .filters = qt.QVariant.new25(allocator, &.{}) };
        return self;
    }
    pub fn deinit(self: *State) void {
        for (self.connections.items) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.connections.deinit(allocator);
        self.filters.delete();
        allocator.destroy(self);
    }
    /// Input changes reset selections in place: QML and sections retain the same
    /// four step objects while their native catalogs and selections are rebuilt.
    pub fn configure(self: *State, source: qt.QObject, machine: qt.QVariant, selected_printer: ?qt.QObject, initial: qt.QObject, config: print.Config, filters: qt.QVariant, dental: bool) !void {
        const code = initial.property("versionedMaterialCode");
        defer code.delete();
        const name = initial.property("materialName");
        defer name.delete();
        const adaptive = initial.property("isAdaptiveThickness");
        defer adaptive.delete();
        const numeric = initial.property("layerThicknessAsDouble");
        defer numeric.delete();
        const incoming: cards.Thickness = if (adaptive.toBool()) .adaptive else .{ .mm = numeric.toDouble() };
        try self.configureInput(source, machine, selected_printer, initial, .{ .code = code, .name = name }, incoming, config, filters, dental);
    }
    pub fn isReady(self: *const State) bool {
        return self.print_step != null and self.print_step.?.profile_model != null;
    }
    pub fn configureInput(self: *State, source: qt.QObject, machine: qt.QVariant, selected_printer: ?qt.QObject, initial: ?qt.QObject, identity: @import("material/identity.zig").Identity, incoming: ?cards.Thickness, config: print.Config, filters: qt.QVariant, dental: bool) !void {
        if (self.updating) return error.JobSetupSelectionRefreshInProgress;
        if (!source.inherits("PreForm::UI::ListModels::JobSetupPrintersListModel")) return error.ExpectedJobSetupPrintersListModel;
        if (selected_printer) |value| if (!value.inherits("PreForm::Printer::I_Printer")) return error.ExpectedNativePrinter;
        if (initial) |value| if (!value.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
        if (filters.typeId() != Type.QStringList) return error.InvalidMaterialCategoryFilters;
        self.updating = true;
        defer self.updating = false;
        const next_filters = qt.QVariant.new3(filters);
        self.filters.delete();
        self.filters = next_filters;
        self.dental = dental;
        const machines = (try native_context.pluginManager()).property("machineTypes");
        defer machines.delete();
        var printer_pointer = if (selected_printer) |value| value.ptr else null;
        const input_printer = qml.variant(Type.QObjectStar, @ptrCast(&printer_pointer));
        defer input_printer.delete();
        if (self.printer_step) |step| {
            try step.configure(source, machines, machine, input_printer, 1);
        } else self.printer_step = try printer.create(self.object, source, machines, machine, input_printer, 1);
        if (self.material_step) |step| {
            try step.configure(machine, identity, dental, filters, 2);
        } else self.material_step = try material.create(self.object, machine, identity, dental, filters, 2);
        const chosen = self.material_step.?.selected();
        defer chosen.delete();
        const chosen_code = chosen.toString(allocator);
        defer allocator.free(chosen_code);
        if (self.thickness_step) |step| {
            try step.configure(machine, chosen_code, incoming, 3);
        } else self.thickness_step = try thickness.create(self.object, machine, chosen_code, incoming, 3);
        const identifier_value = try self.identifier();
        defer identifier_value.delete();
        const policy = try self.options(machine, selected_printer, config);
        defer policy.deinit();
        // Repairing the material or thickness must not retain an incompatible
        // incoming profile. A matching custom profile keeps its full value.
        const incoming_profile: ?*anyopaque = compatible: {
            const profile_value = initial orelse break :compatible null;
            const layer = incoming orelse break :compatible null;
            const selected_layer = self.thickness_step.?.selected() orelse break :compatible null;
            if (!@import("material/version.zig").sameCode(identity.code, chosen) or !layer.eql(selected_layer)) break :compatible null;
            const supports = try qml.invoke(profile_value, "qml_supportsMachineTypeModel(PreForm::MachineTypeModel)", &.{machine});
            defer supports.delete();
            break :compatible if (supports.toBool()) @ptrCast(profile_value.ptr) else null;
        };
        if (self.print_step) |step| {
            try step.configure(identifier_value, incoming_profile, policy, 4, false);
        } else self.print_step = try print.create(self.object, identifier_value, incoming_profile, policy, 4);
        if (self.connections.items.len == 0) try self.connectSteps();
        self.emit();
    }

    fn connect(self: *State, source: qt.QObject, signal: [:0]const u8, target: [:0]const u8) !void {
        try self.connections.ensureUnusedCapacity(allocator, 1);
        if (self.controller) |controller| {
            const slot: ?[:0]const u8 = if (std.mem.eql(u8, target, "1printerSelected()"))
                (if (std.mem.eql(u8, signal, "2printerTypeForSceneChanged()")) "1onPrinterTypeSelected()" else "1onPrinterSelected()")
            else if (std.mem.eql(u8, target, "1materialSelected()"))
                "1onMaterialSelectionChanged()"
            else if (std.mem.eql(u8, target, "1thicknessSelected()"))
                "1onLayerThicknessSelectionChanged()"
            else if (std.mem.eql(u8, target, "1printSelected()"))
                "1onPrintSettingSelectionChanged()"
            else if (std.mem.eql(u8, target, "1optionsChanged()"))
                (if (std.mem.eql(u8, signal, "2timelapseEnabledChanged()")) "1onTimelapseEnabledChanged()" else "1onSeamlineSettingSelected()")
            else
                null;
            if (slot) |signature| {
                self.connections.appendAssumeCapacity(qt.QObject.connect(source, signal, controller, signature));
                return;
            }
        }
        self.connections.appendAssumeCapacity(qt.QObject.connect(source, signal, self.object, target));
    }
    pub fn setController(self: *State, controller: qt.QObject) !void {
        for (self.connections.items) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.connections.clearRetainingCapacity();
        self.controller = controller;
        try self.connectSteps();
    }
    fn connectSteps(self: *State) !void {
        const printer_object = self.printer_step.?.base.object;
        try self.connect(printer_object, "2printerTypeForSceneChanged()", "1printerSelected()");
        try self.connect(printer_object, "2selectedPrinterChanged()", "1printerSelected()");
        try self.connect(printer_object, "2requestLogin()", "2requestLogin()");
        try self.connect(self.material_step.?.base.object, "2selectionChanged()", "1materialSelected()");
        try self.connect(self.thickness_step.?.base.object, "2selectionChanged()", "1thicknessSelected()");
        const print_object = self.print_step.?.base.object;
        try self.connect(print_object, "2printSettingSelectionChanged()", "1printSelected()");
        inline for (.{ "2seamlineSelectionChanged()", "2jobLabelEnabledChanged()", "2bp2OptimizedChanged()", "2timelapseEnabledChanged()" }) |signal|
            try self.connect(print_object, signal, "1optionsChanged()");
        try self.connect(print_object, "2requestDashboardView(QString)", "2requestDashboardView(QString)");
        try self.connect(print_object, "2requestOpenPrintSettingsEditor()", "2requestOpenPrintSettingsEditor()");
    }
    fn emit(self: *State) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.selectionsChanged), &args);
    }
    pub fn identifier(self: *State) !qt.QVariant {
        const machine = self.printer_step.?.machine();
        defer machine.delete();
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const machine_id = try profiles.machineIdentifier(machine, diagnostic);
        defer machine_id.delete();
        var values = machine_id.toMap(allocator);
        defer {
            for (values.keys()) |key| allocator.free(key);
            for (values.values()) |value| value.delete();
            values.deinit(allocator);
        }
        {
            const code = self.material_step.?.selected();
            errdefer code.delete();
            const key = try allocator.dupe(u8, "versioned_material_code");
            errdefer allocator.free(key);
            try values.put(allocator, key, code);
        }
        if (self.thickness_step.?.selected()) |selected| {
            const value = switch (selected) {
                .adaptive => qt.QVariant.new24("adaptive"),
                .mm => |number| qt.QVariant.new9(number),
            };
            errdefer value.delete();
            const key = try allocator.dupe(u8, "layer_thickness_mm");
            errdefer allocator.free(key);
            try values.put(allocator, key, value);
        }
        return qt.QVariant.new22(allocator, values);
    }
    fn options(_: *State, machine: qt.QVariant, selected_printer: ?qt.QObject, previous: print.Config) !print.Config {
        const capabilities = try @import("print/options.zig").printerCapabilities(machine);
        defer capabilities.delete();
        var values = capabilities.toMap(allocator);
        defer {
            for (values.keys()) |key| allocator.free(key);
            for (values.values()) |value| value.delete();
            values.deinit(allocator);
        }
        var result = previous.copy();
        errdefer result.deinit();
        inline for (.{ "job_label_supported", "seamline_supported", "bp2_supported", "timelapse_supported" }) |name| {
            const value = values.get(name) orelse return error.NativePrinterCapabilitiesFailed;
            if (value.typeId() != Type.Bool) return error.NativePrinterCapabilitiesFailed;
            @field(result, name) = value.toBool();
        }
        // The desktop disables this option for a cloud-queue selection.
        if (selected_printer) |object| {
            const cloud_queue = object.property("isCloudQueue");
            defer cloud_queue.delete();
            result.timelapse_supported = result.timelapse_supported and !cloud_queue.toBool();
        }
        return result;
    }
    pub fn selectedPrinter(self: *State) !?qt.QObject {
        const value = qt.QVariant.new3(self.printer_step.?.selected);
        defer value.delete();
        if (!value.isValid()) return null;
        if (!value.convert2(Type.QObjectStar)) return error.ExpectedNativePrinter;
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return null;
        const object = qt.QObject{ .ptr = @ptrCast(pointer) };
        if (!object.inherits("PreForm::Printer::I_Printer")) return error.ExpectedNativePrinter;
        return object;
    }
    fn rebuild(self: *State, start: Start) !void {
        if (self.updating) return;
        self.updating = true;
        defer self.updating = false;
        const machine = self.printer_step.?.machine();
        defer machine.delete();
        if (start == .material) {
            const code = self.material_step.?.selected();
            defer code.delete();
            const name = if (self.material_step.?.model) |model| try model.materialName(code) else null;
            defer if (name) |value| value.delete();
            try self.material_step.?.configure(machine, .{ .code = code, .name = name }, self.dental, self.filters, 2);
        }
        if (start != .print) {
            const code = self.material_step.?.selected();
            defer code.delete();
            const text = code.toString(allocator);
            defer allocator.free(text);
            try self.thickness_step.?.configure(machine, text, self.thickness_step.?.selected(), 3);
        }
        const identifier_value = try self.identifier();
        defer identifier_value.delete();
        const config = try self.options(machine, try self.selectedPrinter(), self.print_step.?.config.?);
        defer config.deinit();
        try self.print_step.?.configure(identifier_value, null, config, 4, true);
        self.emit();
    }
    pub fn refresh(self: *State) !void {
        if (self.updating) return;
        const code = self.material_step.?.selected();
        defer code.delete();
        const text = code.toString(allocator);
        defer allocator.free(text);
        if (text.len == 0) return self.rebuild(.material);
        if (self.thickness_step.?.selected() == null) return self.rebuild(.thickness);
        if (self.print_step.?.profile_model.?.selected == null) return self.rebuild(.print);
    }
    pub fn updatedPrintSetting(self: *State) !?*anyopaque {
        return self.print_step.?.updatedPrintSetting();
    }
    fn selectionText(model: ?*@import("selection.zig").Selection) !qt.QVariant {
        const value = model orelse return qt.QVariant.new24("");
        const selected = value.selected orelse return qt.QVariant.new24("");
        for (value.cards.items) |card| if (card.choice) |choice| {
            if (try choice.eql(selected)) return qt.QVariant.new3(card.values[@intFromEnum(cards.Field.title)]);
        };
        return error.ExpectedJobSetupSelectedCard;
    }
    pub fn profile(self: *State) ?qt.QObject {
        const model = self.print_step.?.profile_model orelse return null;
        const selected = model.selected orelse return null;
        return if (selected == .profile) selected.profile else null;
    }
    fn snapshot(self: *State) !qt.QVariant {
        const meta = qt.QMetaType.fromName("PreForm::PrintSettings::QmlPrintSetting*");
        defer meta.delete();
        var pointer: ?*anyopaque = null;
        if (self.profile()) |value| {
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            pointer = try profiles.cloneProfile(@ptrCast(value.ptr), diagnostic);
            if (pointer) |object| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(object) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        }
        return qt.QVariant.new44(meta, @ptrCast(&pointer));
    }
    pub fn stepList(self: *State) qt.QVariant {
        const objects = .{ self.printer_step.?.base.object, self.material_step.?.base.object, self.thickness_step.?.base.object, self.print_step.?.base.object };
        var values: [objects.len]qt.QVariant = undefined;
        inline for (objects, 0..) |object, index| {
            var pointer = object.ptr;
            values[index] = qml.variant(Type.QObjectStar, @ptrCast(&pointer));
        }
        defer for (values) |value| value.delete();
        return qt.QVariant.new20(&values);
    }
    pub fn dispatch(self: *State, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const field = std.enums.fromInt(Field, index) orelse return;
            const value = switch (field) {
                .stepList => self.stepList(),
                .printer => blk: {
                    var pointer: ?*anyopaque = if (try self.selectedPrinter()) |object| @ptrCast(object.ptr) else null;
                    break :blk qml.variant(Type.QObjectStar, @ptrCast(&pointer));
                },
                .machineTypeForScene => self.printer_step.?.machine(),
                .materialCode => self.material_step.?.selected(),
                .materialNameWithVersion => blk: {
                    const code = self.material_step.?.selected();
                    defer code.delete();
                    break :blk (try self.material_step.?.model.?.materialNameWithVersion(code)) orelse qt.QVariant.new24("");
                },
                .layerThickness => try selectionText(self.thickness_step.?.model),
                .seamlineSetting => try selectionText(self.print_step.?.seamline_model),
                .printSettingName => if (self.profile()) |profile_value| profile_value.property("name") else qt.QVariant.new24(""),
                .printSetting => try self.snapshot(),
                .isConfirmButtonEnabled => qt.QVariant.new8(self.profile() != null),
            };
            defer value.delete();
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (std.enums.fromInt(Method, index) orelse return) {
            .selectionsChanged, .requestLogin, .requestDashboardView, .requestOpenPrintSettingsEditor => |method| Object.emit(self.object, @intFromEnum(method), args[0..if (method == .requestDashboardView) 2 else 1]),
            .refresh => try self.refresh(),
            .updatedPrintSetting => {
                const pointer = try self.updatedPrintSetting();
                if (args[0] != null) {
                    qml.arg(?*anyopaque, args, 0).* = pointer;
                    if (pointer) |value| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(value) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                } else if (pointer) |value| (qt.QObject{ .ptr = @ptrCast(value) }).delete();
            },
            .printerSelected => try self.rebuild(.material),
            .materialSelected => try self.rebuild(.thickness),
            .thicknessSelected => try self.rebuild(.print),
            .printSelected, .optionsChanged => if (!self.updating) self.emit(),
        };
    }
};
