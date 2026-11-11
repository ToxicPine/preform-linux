//! Dental preset workflow over the shared controller and its four working steps.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const generic = @import("../controller.zig");
const steps = @import("../step.zig");
const presets = @import("../../presets/preset.zig");
const registry = @import("../../presets/registry.zig");
const documents = @import("../../presets/document.zig");
const editor = @import("preset_edit.zig");
const preset_step = @import("select_preset.zig");
const template_step = @import("select_template.zig");
const orientation = @import("orientation.zig");
const supports = @import("supports.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const Object = qml.Object(Controller);
const Mode = enum { apply, edit, create };
const Signal = enum(i32) { presetsRegistryChanged, orientationChanged, supportsChanged, addPresetRequested, editPresetRequested, addPresetFromTemplateRequested };
const Method = enum(i32) {
    onPresetSelectionChanged = std.enums.values(Signal).len,
    onPrinterSelected,
    onPrinterTypeChanged,
    onTemplateSelectionChanged,
    onTemplatePrinterFilterChanged,
    onTemplatePrinterChangeRequested,
    onOrientationSelected,
    onSupportsChanged,
    onPrintSettingSelectionChanged,
    onMaterialSelectionChanged,
    onLayerThicknessSelectionChanged,
    onPresetsRegistryChanged,
    onAddPresetRequested,
    onEditPresetRequested,
    onAddPresetFromTemplateRequested,
    onDeletePresetRequested,
    onPresetStateChanged,
    onIsPresetSelectedChanged,
    qml_saveJobSetupSelections,
    qml_requestAddPreset,
    qml_requestEditPreset,
    qml_requestAddPresetFromTemplate,
    qml_shouldReapplyPreset,
    qml_initializeSelections,
    registryDestroyed,
};

pub fn register() !void {
    try generic.register();
    try Object.register("UI.JobSetup", "DentalJobSetupController");
}
fn pointer(name: [:0]const u8, target: ?qt.QObject) qt.QVariant {
    const meta = qt.QMetaType.fromName(name);
    defer meta.delete();
    var address = if (target) |value| value.ptr else null;
    return qt.QVariant.new44(meta, @ptrCast(&address));
}
fn object(value: qt.QVariant) ?qt.QObject {
    const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData() orelse return null))).* orelse return null;
    return .{ .ptr = @ptrCast(address) };
}
fn field(value: qt.QVariant, key: []const u8) qt.QVariant {
    var map = value.toMap(allocator);
    defer {
        for (map.keys()) |name| allocator.free(name);
        for (map.values()) |entry| entry.delete();
        map.deinit(allocator);
    }
    return if (map.get(key)) |entry| qt.QVariant.new3(entry) else qt.QVariant.new();
}
fn equal(a: qt.QVariant, b: qt.QVariant) bool {
    if (a.typeId() != b.typeId()) return false;
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}

pub const Controller = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::DentalJobSetupController";
    pub const Base = generic.Object;
    base: generic.Controller,
    preset: *preset_step.Step = undefined,
    template: *template_step.Step = undefined,
    direction: *orientation.Step = undefined,
    support: *supports.Step = undefined,
    source: ?qt.QObject = null,
    source_connection: ?qt.QMetaObject__Connection = null,
    connections: std.ArrayList(qt.QMetaObject__Connection) = .empty,
    mode: Mode = .apply,
    name: qt.QVariant,
    updating: bool = false,

    const extension = generic.Extension{ .read = readPresentation, .set_preset_text = setText, .save = save };

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const typed = signal == .editPresetRequested or signal == .addPresetFromTemplateRequested;
            const method = builder.addSignal(@tagName(signal) ++ if (typed) "(" ++ presets.pointer_name ++ ")" else "()");
            method.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const typed = switch (method) {
                .onEditPresetRequested,
                .onAddPresetFromTemplateRequested,
                .onDeletePresetRequested,
                .qml_requestEditPreset,
                .qml_requestAddPresetFromTemplate,
                => true,
                else => false,
            };
            const signature = @tagName(method) ++ if (typed) "(" ++ presets.pointer_name ++ ")" else if (method == .onTemplatePrinterChangeRequested) "(QObject*)" else "()";
            const descriptor = if (@intFromEnum(method) < @intFromEnum(Method.qml_saveJobSetupSelections) or method == .registryDestroyed)
                builder.addSlot(signature)
            else
                builder.addMethod2(signature, if (method == .qml_shouldReapplyPreset) "bool" else "void");
            if (@intFromEnum(method) < @intFromEnum(Method.qml_saveJobSetupSelections) or method == .registryDestroyed)
                descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            if (method == .qml_shouldReapplyPreset) descriptor.setConst();
            if (method == .qml_requestEditPreset or method == .qml_requestAddPresetFromTemplate)
                descriptor.setParameterNames(allocator, &.{"preset"});
            if (method == .onTemplatePrinterChangeRequested) descriptor.setParameterNames(allocator, &.{"printer"});
            descriptor.delete();
        }
        const property = builder.addProperty32("presetsRegistry", registry.Registry.qt_class_name ++ "*", 0);
        property.setReadable(true);
        property.setWritable(true);
        property.setEnumOrFlag(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(owner: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        errdefer allocator.destroy(self);
        self.* = .{ .base = undefined, .name = qt.QVariant.new24("") };
        errdefer self.name.delete();
        try self.base.initialize(owner);
        errdefer self.base.release();
        self.base.dental = true;
        self.preset = try preset_step.create(owner, null, null, 0);
        self.template = try template_step.create(owner, null, null, 0);
        self.direction = try orientation.create(owner, 0, 0);
        self.support = try supports.create(owner, 0);
        self.base.extension = &extension;
        return self;
    }
    fn connect(self: *Controller, sender: qt.QObject, signal: [:0]const u8, slot: [:0]const u8) !void {
        try self.connections.ensureUnusedCapacity(allocator, 1);
        self.connections.appendAssumeCapacity(qt.QObject.connect(sender, signal, self.base.object, slot));
    }
    pub fn ready(self: *Controller) !void {
        try self.base.ready();
        inline for (.{
            .{ "2presetsRegistryChanged()", "1onPresetsRegistryChanged()" },
            .{ "2addPresetRequested()", "1onAddPresetRequested()" },
            .{ "2editPresetRequested(" ++ presets.pointer_name ++ ")", "1onEditPresetRequested(" ++ presets.pointer_name ++ ")" },
            .{ "2addPresetFromTemplateRequested(" ++ presets.pointer_name ++ ")", "1onAddPresetFromTemplateRequested(" ++ presets.pointer_name ++ ")" },
        }) |entry| try self.connect(self.base.object, entry[0], entry[1]);
        inline for (.{
            .{ "2selectionChanged()", "1onPresetSelectionChanged()" },
            .{ "2isPresetSelectedChanged()", "1onIsPresetSelectedChanged()" },
            .{ "2addPresetRequested()", "2addPresetRequested()" },
            .{ "2editPresetRequested(" ++ presets.pointer_name ++ ")", "2editPresetRequested(" ++ presets.pointer_name ++ ")" },
            .{ "2deletePresetRequested(" ++ presets.pointer_name ++ ")", "1onDeletePresetRequested(" ++ presets.pointer_name ++ ")" },
        }) |entry| try self.connect(self.preset.base.object, entry[0], entry[1]);
        inline for (.{
            .{ "2selectionChanged()", "1onTemplateSelectionChanged()" },
            .{ "2printerTypeFilterChanged()", "1onTemplatePrinterFilterChanged()" },
            .{ "2newPrinterRequested(QObject*)", "1onTemplatePrinterChangeRequested(QObject*)" },
        }) |entry| try self.connect(self.template.base.object, entry[0], entry[1]);
        try self.connect(self.base.state.?.printer_step.?.base.object, "2printerTypeForSceneChanged()", "1onPrinterTypeChanged()");
        try self.connect(self.direction.base.object, "2selectionChanged()", "1onOrientationSelected()");
        try self.connect(self.direction.base.object, "2tiltAngleChanged()", "1onOrientationSelected()");
        try self.connect(self.support.base.object, "2settingsChanged()", "1onSupportsChanged()");
        try self.visibility();
    }
    pub fn deinit(self: *Controller) void {
        for (self.connections.items) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.connections.deinit(allocator);
        self.disconnectRegistry();
        self.name.delete();
        self.base.release();
        allocator.destroy(self);
    }
    fn disconnectRegistry(self: *Controller) void {
        if (self.source_connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.source_connection = null;
    }
    fn emit(self: *Controller, signal: Signal, argument: ?qt.QObject) void {
        var address = if (argument) |value| value.ptr else null;
        var args = [_]?*anyopaque{ null, @ptrCast(&address) };
        Object.emit(self.base.object, @intFromEnum(signal), args[0..if (signal == .editPresetRequested or signal == .addPresetFromTemplateRequested) 2 else 1]);
    }
    fn fromBase(base: *generic.Controller) *Controller {
        return @fieldParentPtr("base", base);
    }
    fn readPresentation(base: *generic.Controller, which: generic.PresentationField) !qt.QVariant {
        const self = fromBase(base);
        return switch (which) {
            .titleText, .confirmButtonText => text: {
                const source: [:0]const u8 = if (which == .titleText) switch (self.mode) {
                    .apply => "",
                    .edit => "Edit Preset",
                    .create => "New Preset",
                } else if (self.mode == .apply) "Apply" else "Save & Apply";
                const translated = qt.QCoreApplication.translate(allocator, qt_class_name, source);
                defer allocator.free(translated);
                break :text qt.QVariant.new24(translated);
            },
            .presetTextFieldValue => qt.QVariant.new3(self.name),
            .showPresetTextField => qt.QVariant.new8(self.mode != .apply),
            .stepList => list: {
                const state = self.base.state.?;
                const objects = .{ self.preset.base.object, self.template.base.object, state.printer_step.?.base.object, state.material_step.?.base.object, state.thickness_step.?.base.object, state.print_step.?.base.object, self.direction.base.object, self.support.base.object };
                var values: [objects.len]qt.QVariant = undefined;
                inline for (objects, 0..) |entry, index| values[index] = pointer("QObject*", entry);
                defer for (values) |value| value.delete();
                break :list qt.QVariant.new20(&values);
            },
        };
    }
    fn setText(base: *generic.Controller, text: qt.QVariant) !void {
        const self = fromBase(base);
        if (equal(self.name, text)) return;
        const next = qt.QVariant.new3(text);
        self.name.swap(next);
        next.delete();
        base.emit(.presetTextFieldValueChanged);
    }
    fn visible(step: *steps.Step, show: bool) !void {
        const value = qt.QVariant.new8(show);
        defer value.delete();
        try step.set(.visible, value);
    }
    fn visibility(self: *Controller) !void {
        const editing = self.mode != .apply;
        try visible(&self.preset.base, !editing);
        try visible(&self.template.base, editing);
        try visible(&self.base.state.?.printer_step.?.base, !editing);
        try visible(&self.direction.base, editing or self.preset.selected != null);
        try visible(&self.support.base, editing or self.preset.selected != null);
        try self.base.updateSections();
    }
    fn setMode(self: *Controller, mode: Mode) !void {
        if (self.mode == mode) return;
        self.mode = mode;
        try self.stateChanged();
    }
    fn stateChanged(self: *Controller) !void {
        try self.visibility();
        if (self.preset.selected orelse self.template.selected) |selected| {
            try self.applyPreset(selected);
        } else {
            try self.base.reset();
            try self.template.select(null);
        }
        self.base.emit(.titleTextChanged);
        self.base.emit(.confirmButtonTextChanged);
        self.base.emit(.showPresetTextFieldChanged);
        if (self.mode == .create and self.base.state.?.isReady()) {
            const machine = self.base.state.?.printer_step.?.machine();
            defer machine.delete();
            try self.template.setFilter(machine);
        }
    }
    fn lookup(self: *Controller, method: enum { custom, default }, id: qt.QVariant) !?qt.QObject {
        const source = self.source orelse return null;
        const text = id.toString(allocator);
        defer allocator.free(text);
        const uuid = qt.QUuid.new6(text);
        defer uuid.delete();
        const argument = qt.QVariant.new29(uuid);
        defer argument.delete();
        const result = try qml.invoke(source, if (method == .custom) "findCustomPreset(QUuid)" else "findDefaultPreset(QUuid)", &.{argument});
        defer result.delete();
        return object(result);
    }
    fn updateCategory(self: *Controller) !void {
        const splint = if (self.template.selected) |selected|
            if (self.source) |source| try registry.isSplintTemplate(source, (try presets.state(selected)).properties[1]) else false
        else
            false;
        if (self.direction.selected == .vertical or self.direction.selected == .vertical_splint)
            self.direction.select(if (splint) .vertical_splint else .vertical);
        self.direction.category = if (splint) 1 else 0;
    }
    fn applyPreset(self: *Controller, selected: qt.QObject) anyerror!void {
        if (self.updating) return;
        self.updating = true;
        defer self.updating = false;
        const preset = try presets.state(selected);
        const source = self.source orelse return;
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const document = try documents.resolve(preset.properties[6], try registry.sourcePath(source), diagnostic);
        defer document.deinit();
        const ancestor = try self.lookup(.default, preset.properties[1]);
        defer if (ancestor) |value| value.delete();
        try self.template.select(ancestor);
        try self.updateCategory();
        try setText(&self.base, preset.properties[2]);
        const machine_name = field(document.global, "machine_type");
        defer machine_name.delete();
        const machine_text = machine_name.toString(allocator);
        defer allocator.free(machine_text);
        const machine = try @import("../../presets/resolution.zig").machineModel(machine_text, diagnostic);
        defer machine.delete();
        const profile = preset.profile orelse return error.InvalidPresetProfile;
        _ = try self.base.selectProfile(machine, profile, preset.bp2);
        try self.support.configure(profile);
        const orientation_value = field(document.model, "orientation");
        defer orientation_value.delete();
        const normalize = field(orientation_value, "normalize");
        defer normalize.delete();
        const rotation = field(orientation_value, "tilt_user_deg");
        defer rotation.delete();
        const angles = rotation.toList(allocator);
        defer allocator.free(angles);
        defer for (angles) |value| value.delete();
        const tilt: f32 = if (angles.len == 3) @floatCast(angles[1].toDouble()) else 0;
        self.direction.select(if (!normalize.toBool()) .none else if (tilt == 0) .flat else if (tilt == -90) .vertical else if (tilt == 90) .vertical_splint else .tilted);
        self.direction.setDegrees(tilt);
        const enabled = qt.QVariant.new8(preset.overrides != null);
        defer enabled.delete();
        if (!self.support.base.object.setProperty("useSupports", enabled)) return error.SupportSelectionAssignmentFailed;
        if (preset.overrides) |overrides| {
            const applied = try @import("../../presets/support.zig").applied(overrides, false);
            var value = self.support.value;
            value.raft = applied.raft_type;
            value.density = applied.density;
            value.point = applied.point_size;
            value.label = applied.flags & 1 != 0;
            value.internal = applied.flags & 2 != 0;
            value.bundled = applied.flags & 4 != 0;
            value.breakaway = applied.flags & 8 != 0;
            try self.support.replace(value);
        }
        try self.visibility();
    }
    fn selection(self: *Controller, signature: [:0]const u8) !void {
        if (self.updating or !self.base.state.?.isReady() or self.base.state.?.updating) return;
        const keep_bp2 = self.mode == .apply and self.preset.selected != null and std.mem.eql(u8, signature, "printerSelected()");
        const previous_bp2 = self.base.state.?.print_step.?.config.?.bp2_optimized;
        const result = try qml.invoke(self.base.state.?.object, signature, &.{});
        result.delete();
        if (keep_bp2) {
            const value = qt.QVariant.new8(previous_bp2);
            defer value.delete();
            if (!self.base.state.?.print_step.?.base.object.setProperty("bp2Optimized", value)) return error.Bp2SelectionAssignmentFailed;
        }
        if (self.base.state.?.profile()) |profile| try self.support.configure(profile);
        try self.visibility();
    }
    fn initializeSelections(self: *Controller) !void {
        const source = self.source orelse return;
        const result = try qml.invoke(source, "getWorkingPreset()", &.{});
        defer result.delete();
        const working = object(result) orelse return;
        defer working.delete();
        const stored = try self.lookup(.custom, (try presets.state(working)).properties[0]) orelse return;
        defer stored.delete();
        try self.preset.select(stored);
        try self.applyPreset(working);
    }
    fn buildDocument(self: *Controller) !?qt.QVariant {
        const source = self.source orelse return null;
        const template = self.template.selected orelse return null;
        if (!self.base.state.?.isReady()) return null;
        const profile = self.base.state.?.profile() orelse return null;
        const selected = self.preset.selected;
        if (self.mode != .create and selected == null) return null;
        const identity = if (self.mode == .create) qt.QUuid.createUuid() else identity: {
            const text = (try presets.state(selected.?)).properties[0].toString(allocator);
            defer allocator.free(text);
            break :identity qt.QUuid.new6(text);
        };
        defer identity.delete();
        const template_state = try presets.state(template);
        const template_text = template_state.properties[0].toString(allocator);
        defer allocator.free(template_text);
        const template_id = qt.QUuid.new6(template_text);
        defer template_id.delete();
        const name = (if (self.mode == .apply) (try presets.state(selected.?)).properties[2] else self.name).toString(allocator);
        defer allocator.free(name);
        const source_kind = profile.property("source");
        defer source_kind.delete();
        const uuid_value = profile.property("id");
        defer uuid_value.delete();
        const uuid_text = uuid_value.toString(allocator);
        defer allocator.free(uuid_text);
        const uuid = qt.QUuid.new6(uuid_text);
        defer uuid.delete();
        const code_value = profile.property("versionedMaterialCode");
        defer code_value.delete();
        const code = code_value.toString(allocator);
        defer allocator.free(code);
        const setting = profile.property("printSettingCode");
        defer setting.delete();
        const setting_text = setting.toString(allocator);
        defer allocator.free(setting_text);
        if (source_kind.toInt() == 0 and code.len < 3) return error.InvalidMaterialCode;
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const original = try documents.resolve(template_state.properties[6], try registry.sourcePath(source), diagnostic);
        defer original.deinit();
        return try editor.build(original, .{
            .id = identity,
            .template_id = template_id,
            .name = name,
            .material = if (source_kind.toInt() != 0) .{ .profile = uuid } else .{ .builtin = .{
                .name = code[0 .. code.len - 2],
                .version = try std.fmt.parseInt(u32, code[code.len - 2 ..], 10),
                .print_setting = setting_text,
            } },
            .thickness = self.base.state.?.thickness_step.?.selected() orelse return null,
            .bp2 = self.base.state.?.print_step.?.config.?.bp2_optimized,
            .orientation = self.direction.settings(),
            .supports = self.support.settings(),
        });
    }
    const Candidate = struct {
        owner: qt.QObject,
        value: ?qt.QObject,
        fn make(source: qt.QObject, data: qt.QVariant, persist: bool) !Candidate {
            const result = try qml.invoke(source, if (persist) "saveCustomPreset(QVariantMap)" else "makeCustomPreset(QVariantMap)", &.{data});
            defer result.delete();
            const owner = object(result) orelse return error.ExpectedPresetCreationResult;
            const state = qml.Object(presets.CreationResult).from(owner);
            return .{ .owner = owner, .value = if (state.success) state.value else null };
        }
    };
    fn save(base: *generic.Controller) !void {
        const self = fromBase(base);
        const source = self.source orelse return;
        if (!base.state.?.isReady()) return;
        try base.saveSelections();
        if (self.mode == .apply and self.preset.selected == null) return self.setWorking(null);
        const data = try self.buildDocument() orelse return;
        defer data.delete();
        // Preserve the UUID and atomically replace after successful validation;
        // deleting before saving could lose the user's existing preset on error.
        const candidate = try Candidate.make(source, data, self.mode != .apply);
        defer candidate.owner.delete();
        if (candidate.value) |value| try self.setWorking(value);
    }
    fn setWorking(self: *Controller, value: ?qt.QObject) !void {
        const source = self.source orelse return;
        const input = pointer(presets.pointer_name, value);
        defer input.delete();
        const result = try qml.invoke(source, "setWorkingPreset(" ++ presets.pointer_name ++ ")", &.{input});
        result.delete();
    }
    fn shouldReapply(self: *Controller) !bool {
        if (self.mode == .apply and self.preset.selected == null) return false;
        const source = self.source orelse return false;
        const data = try self.buildDocument() orelse return false;
        defer data.delete();
        const candidate = try Candidate.make(source, data, false);
        defer candidate.owner.delete();
        if (candidate.value == null) return false;
        if (self.mode != .apply) return true;
        const result = try qml.invoke(source, "getWorkingPreset()", &.{});
        defer result.delete();
        const working = object(result) orelse return true;
        defer working.delete();
        const previous = (try presets.state(working)).properties[6];
        inline for (.{ "GlobalSettings", "ModelSettings" }) |key| {
            const a = field(previous, key);
            defer a.delete();
            const b = field(data, key);
            defer b.delete();
            if (!equal(a, b)) return true;
        }
        return false;
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            qml.arg(?*anyopaque, args, 0).* = if (self.source) |value| @ptrCast(value.ptr) else null;
        } else if (call == Call.WriteProperty) {
            const address = qml.arg(?*anyopaque, args, 0).*;
            const next: ?qt.QObject = if (address) |value| .{ .ptr = @ptrCast(value) } else null;
            if (self.source) |previous| {
                if (next) |value| if (previous.ptr == value.ptr) return;
            } else if (next == null) return;
            if (next) |value| if (!value.inherits(registry.Registry.qt_class_name)) return error.ExpectedPresetRegistry;
            self.disconnectRegistry();
            self.source = next;
            if (next) |value| self.source_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.base.object, "1registryDestroyed()");
            self.emit(.presetsRegistryChanged, null);
        } else if (call == Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                Object.emit(self.base.object, index, args[0..if (signal == .editPresetRequested or signal == .addPresetFromTemplateRequested) 2 else 1]);
                return;
            }
            switch (std.enums.fromInt(Method, index) orelse return) {
                .registryDestroyed => self.source = null,
                .onPresetsRegistryChanged => {
                    try self.preset.setRegistry(self.source);
                    try self.template.setRegistry(self.source);
                },
                .onPresetSelectionChanged => if (self.preset.selected) |value| try self.applyPreset(value),
                .onIsPresetSelectedChanged => try self.visibility(),
                .onTemplateSelectionChanged => {
                    try self.updateCategory();
                    if (self.mode != .apply) if (self.template.selected) |value| try self.applyPreset(value);
                },
                .onTemplatePrinterFilterChanged => if (!self.updating and self.mode != .apply) {
                    if (self.template.selected) |value| try self.applyPreset(value);
                },
                .onTemplatePrinterChangeRequested => {
                    const value = qml.variant(Type.QObjectStar, args[1].?);
                    defer value.delete();
                    if (!self.base.state.?.printer_step.?.base.object.setProperty("selectedPrinter", value)) return error.PrinterSelectionAssignmentFailed;
                },
                .onOrientationSelected => self.emit(.orientationChanged, null),
                .onSupportsChanged => self.emit(.supportsChanged, null),
                .onPrintSettingSelectionChanged => try self.selection("printSelected()"),
                .onMaterialSelectionChanged => try self.selection("materialSelected()"),
                .onLayerThicknessSelectionChanged => try self.selection("thicknessSelected()"),
                .onPrinterSelected => try self.selection("printerSelected()"),
                .onPrinterTypeChanged => if (!self.updating) {
                    if (self.base.state.?.isReady()) {
                        const selected = self.preset.selected;
                        if (self.mode == .apply and selected != null) {
                            const machine = self.base.state.?.printer_step.?.machine();
                            defer machine.delete();
                            const profile = (try presets.state(selected.?)).profile orelse return error.InvalidPresetProfile;
                            const compatible = try qml.invoke(profile, "qml_supportsMachineTypeModel(PreForm::MachineTypeModel)", &.{machine});
                            defer compatible.delete();
                            if (!compatible.toBool()) try self.preset.select(null);
                        }
                        if (self.base.state.?.profile()) |profile| try self.support.configure(profile);
                        try self.visibility();
                    }
                },
                .onAddPresetRequested => {
                    if (self.preset.selected) |selected| {
                        const ancestor = try self.lookup(.default, (try presets.state(selected)).properties[1]);
                        defer if (ancestor) |value| value.delete();
                        if (ancestor) |value| try self.template.select(value);
                    }
                    try self.setMode(.create);
                },
                .onEditPresetRequested => {
                    const address = qml.arg(?*anyopaque, args, 1).*;
                    try self.preset.select(if (address) |value| .{ .ptr = @ptrCast(value) } else null);
                    try self.setMode(.edit);
                },
                .onAddPresetFromTemplateRequested => {
                    const address = qml.arg(?*anyopaque, args, 1).*;
                    const selected: ?qt.QObject = if (address) |value| .{ .ptr = @ptrCast(value) } else null;
                    try self.setMode(.create);
                    try self.template.select(selected);
                    if (selected) |value| try self.applyPreset(value);
                },
                .onDeletePresetRequested => {
                    const address = qml.arg(?*anyopaque, args, 1).* orelse return;
                    const value = try presets.state(.{ .ptr = @ptrCast(address) });
                    const text = value.properties[0].toString(allocator);
                    defer allocator.free(text);
                    const uuid = qt.QUuid.new6(text);
                    defer uuid.delete();
                    const input = qt.QVariant.new29(uuid);
                    defer input.delete();
                    const result = try qml.invoke(self.source orelse return, "deleteCustomPreset(QUuid)", &.{input});
                    defer result.delete();
                    if (result.toBool()) if (self.preset.selected) |selected| {
                        if (equal((try presets.state(selected)).properties[0], value.properties[0])) try self.preset.select(null);
                    };
                },
                .onPresetStateChanged => try self.stateChanged(),
                .qml_saveJobSetupSelections => try save(&self.base),
                .qml_shouldReapplyPreset => qml.arg(bool, args, 0).* = try self.shouldReapply(),
                .qml_initializeSelections => try self.initializeSelections(),
                .qml_requestAddPreset => self.emit(.addPresetRequested, null),
                .qml_requestEditPreset, .qml_requestAddPresetFromTemplate => |method| {
                    const address = qml.arg(?*anyopaque, args, 1).*;
                    self.emit(if (method == .qml_requestEditPreset) .editPresetRequested else .addPresetFromTemplateRequested, if (address) |value| .{ .ptr = @ptrCast(value) } else null);
                },
            }
        }
    }
};
