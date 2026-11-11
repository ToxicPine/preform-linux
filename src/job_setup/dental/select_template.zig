//! Dental templates, native printer families and upstream selection transitions.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const presets = @import("../../presets/preset.zig");
const registry = @import("../../presets/registry.zig");
const selection = @import("preset_selection.zig");
const printers = @import("../printer/types.zig");
const catalog = @import("../../printers/types.zig");
const native_context = @import("../../native/context.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
const Signal = enum(i32) { selectionChanged, selectedTemplateChanged, templateSelectionModelChanged, printerTypeFilterChanged, newPrinterRequested };
const Method = enum(i32) { qml_requestNewPrinterWithMachineType = std.enums.values(Signal).len, registryDestroyed, printersDestroyed, modelSelected };

pub fn register() !void {
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "SelectTemplateStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits(Step.qt_class_name)) return error.ExpectedSelectTemplateStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, source: ?qt.QObject, selected: ?qt.QObject, number: i32) !*Step {
    _ = try native_context.library();
    if (number < 0) return error.InvalidJobSetupStepNumber;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    const value = qt.QVariant.new4(number);
    defer value.delete();
    try self.base.set(.number, value);
    try self.setRegistry(source);
    try self.select(selected);
    return self;
}

pub const Step = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::SelectTemplateStep";
    pub const Base = base.Object;
    base: base.Step,
    source: ?qt.QObject = null,
    source_connection: ?qt.QMetaObject__Connection = null,
    printer_list: ?qt.QObject = null,
    printer_connection: ?qt.QMetaObject__Connection = null,
    printers_exposed: bool = false,
    filter: qt.QVariant,
    selected: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ if (name == .newPrinterRequested) "(QObject*)" else "()");
            if (name == .newPrinterRequested) signal.setParameterNames(allocator, &.{"printer"});
            signal.delete();
        }
        inline for (std.enums.values(Method)) |name| {
            const signature = @tagName(name) ++ if (name == .qml_requestNewPrinterWithMachineType) "(QObject*,PreForm::MachineTypeModel)" else "()";
            const method = if (name == .qml_requestNewPrinterWithMachineType) builder.addMethod2(signature, "void") else builder.addSlot(signature);
            if (name == .qml_requestNewPrinterWithMachineType) method.setParameterNames(allocator, &.{ "printer", "machineTypeId" }) else method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (.{
            .{ "templateSelectionModel", selection.Selection.qt_class_name ++ "*", @intFromEnum(Signal.templateSelectionModelChanged) },
            .{ "filterablePrinterTypes", printers.Model.qt_class_name ++ "*", -1 },
            .{ "printerTypeFilter", "PreForm::MachineTypeModel", @intFromEnum(Signal.printerTypeFilterChanged) },
        }) |spec| {
            const property = builder.addProperty32(spec[0], spec[1], spec[2]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(spec[2] < 0);
            property.setEnumOrFlag(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object), .filter = qt.QVariant.new() };
        errdefer self.deinit();
        inline for (.{
            .{ base.Field.short_title, "Template" },
            .{ base.Field.title, "Choose a Template" },
            .{ base.Field.description, "Templates contain job settings suggestions based on industry best-practices, but you can override them." },
        }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, qt_class_name, entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupTemplateStep.qml");
        const list = try printers.createDental(null);
        self.printer_list = list.object;
        const first = try list.snapshot(0);
        defer first.delete();
        const machine = try field(first, "machineType");
        defer machine.delete();
        const id = try machineId(machine);
        defer id.delete();
        const initial = try plainMachine(id);
        self.filter.swap(initial);
        initial.delete();
        return self;
    }
    pub fn ready(self: *Step) !void {
        self.printer_connection = qt.QObject.connect(self.printer_list.?, "2destroyed(QObject*)", self.base.object, "1printersDestroyed()");
    }
    pub fn deinit(self: *Step) void {
        disconnect(&self.source_connection);
        disconnect(&self.printer_connection);
        if (!self.printers_exposed) if (self.printer_list) |list| list.delete();
        self.filter.delete();
        self.base.release();
        allocator.destroy(self);
    }
    pub fn setRegistry(self: *Step, source: ?qt.QObject) !void {
        if (source) |value| if (!value.inherits(registry.Registry.qt_class_name)) return error.ExpectedPresetRegistry;
        if (self.source) |current| {
            if (source) |value| if (current.ptr == value.ptr) return;
        } else if (source == null) return;
        disconnect(&self.source_connection);
        self.source = source;
        if (source) |value| self.source_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.base.object, "1registryDestroyed()");
        self.emit(.templateSelectionModelChanged);
    }
    fn assignSelection(self: *Step, candidate: ?qt.QObject) !bool {
        if (self.selected) |current| {
            if (candidate) |value| {
                const a = (try presets.state(current)).properties[0];
                const b = (try presets.state(value)).properties[0];
                const meta = a.metaType();
                defer meta.delete();
                if (meta.equals(a.constData(), b.constData())) return false;
            }
        } else if (candidate == null) return false;
        const next = if (candidate) |value| try presets.copy(self.base.object, value) else null;
        const previous = self.selected;
        self.selected = next;
        if (previous) |value| value.delete();
        const summary = if (next) |value| (try presets.state(value)).properties[2] else qt.QVariant.new24("");
        defer if (next == null) summary.delete();
        try self.base.setSummary(summary);
        return true;
    }
    pub fn select(self: *Step, candidate: ?qt.QObject) !void {
        if (try self.assignSelection(candidate)) try self.selectionChanged(true);
    }
    fn selectionChanged(self: *Step, sync_filter: bool) !void {
        if (sync_filter) try self.syncFilter();
        self.emit(.templateSelectionModelChanged);
        self.emit(.selectionChanged);
    }
    fn syncFilter(self: *Step) !void {
        const list = try printers.from(self.printer_list orelse return);
        const first = try list.snapshot(0);
        defer first.delete();
        var row = qt.QVariant.new3(first);
        defer row.delete();
        const id = if (self.selected) |value| qt.QVariant.new3((try presets.state(value)).properties[5]) else initial: {
            const machine_value = try field(first, "machineType");
            defer machine_value.delete();
            break :initial try machineId(machine_value);
        };
        defer id.delete();
        // The desktop looks up the representative bare ID, falling back to
        // the first fixed row. Family membership is used separately below.
        var index: i32 = 0;
        while (true) : (index += 1) {
            const candidate = try list.snapshot(index);
            defer candidate.delete();
            const machine_value = field(candidate, "machineType") catch break;
            defer machine_value.delete();
            const candidate_id = try machineId(machine_value);
            defer candidate_id.delete();
            if (equal(id, candidate_id)) {
                row.swap(candidate);
                break;
            }
        }
        const next = try field(row, "machineType");
        defer next.delete();
        if (catalog.sameMachine(self.filter, next)) return;
        self.filter.swap(next);
        // Selection-driven synchronization notifies before choosing the first
        // template. Explicit filter requests below notify after that choice.
        self.emit(.printerTypeFilterChanged);
        try self.selectFirst();
    }
    pub fn setFilter(self: *Step, machine: qt.QVariant) !void {
        if (!std.mem.eql(u8, machine.typeName(), "PreForm::MachineTypeModel")) return error.ExpectedMachineTypeModel;
        if (catalog.sameMachine(self.filter, machine)) return;
        const next = qt.QVariant.new3(machine);
        defer next.delete();
        self.filter.swap(next);
        try self.selectFirst();
        self.emit(.printerTypeFilterChanged);
    }
    fn choices(self: *Step) !Choices {
        var result: Choices = .{ .source = try registry.SnapshotList.init(self.source orelse return error.ExpectedPresetRegistry, .default) };
        errdefer result.deinit();
        const name = try catalog.nameForMachine(self.filter);
        defer name.delete();
        const type_meta = qt.QMetaType.fromName("PreForm::PreFormPluginManager::FormlabsPrinterType");
        defer type_meta.delete();
        if (type_meta.sizeOf2() != @sizeOf(i32)) return error.NativePrinterTypeUnavailable;
        const family = qt.QVariant.new44(type_meta, name.constData());
        defer family.delete();
        const details = try catalog.details(null, family);
        defer details.delete();
        const models = try field(details, "supportedMachineTypes");
        defer models.delete();
        const supported = models.toList(allocator);
        defer {
            for (supported) |value| value.delete();
            allocator.free(supported);
        }
        for (result.source.values, 0..) |value, index| {
            const id = (try presets.state(result.source.at(index))).properties[5];
            for (supported) |machine_value| {
                const supported_id = try machineId(machine_value);
                defer supported_id.delete();
                if (equal(id, supported_id)) {
                    try result.values.append(allocator, value);
                    break;
                }
            }
        }
        return result;
    }
    fn selectFirst(self: *Step) anyerror!void {
        if (self.source == null) return;
        var values = try self.choices();
        defer values.deinit();
        if (values.values.items.len == 0) {
            // Upstream dereferences front() here. Keep an unavailable family's
            // empty selection without bouncing back to the default filter.
            if (try self.assignSelection(null)) try self.selectionChanged(false) else self.emit(.templateSelectionModelChanged);
        } else try self.select(values.first());
    }
    fn model(self: *Step) !?*selection.Selection {
        if (self.source == null) return null;
        var values = try self.choices();
        defer values.deinit();
        const list = qt.QVariant.new20(values.values.items);
        defer list.delete();
        const next = try selection.create(null, list, self.selected);
        inline for (.{ .{ "2selectionChanged()", "1modelSelected()" }, .{ "2cardClicked()", "2cardClicked()" } }) |connection| {
            const handle = qt.QObject.connect(next.object, connection[0], self.base.object, connection[1]);
            handle.delete();
        }
        qt.QJSEngine.setObjectOwnership(next.object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return next;
    }
    fn emit(self: *Step, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (index) {
            0 => qml.arg(?*anyopaque, args, 0).* = if (try self.model()) |value| @ptrCast(value.object.ptr) else null,
            1 => {
                self.printers_exposed = true;
                if (self.printer_list) |list| qt.QJSEngine.setObjectOwnership(list, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                qml.arg(?*anyopaque, args, 0).* = if (self.printer_list) |list| @ptrCast(list.ptr) else null;
            },
            2 => {
                qt.QMetaType.destruct(self.filter.typeId(), args[0].?);
                _ = qt.QMetaType.construct(self.filter.typeId(), args[0].?, self.filter.constData());
            },
            else => unreachable,
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                Object.emit(self.base.object, index, args[0..if (signal == .newPrinterRequested) 2 else 1]);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .qml_requestNewPrinterWithMachineType => {
                    const meta = qt.QMetaType.fromName("PreForm::MachineTypeModel");
                    defer meta.delete();
                    const machine = qt.QVariant.new44(meta, args[2].?);
                    defer machine.delete();
                    try self.setFilter(machine);
                    Object.emit(self.base.object, @intFromEnum(Signal.newPrinterRequested), args[0..2]);
                },
                .registryDestroyed => self.source = null,
                .printersDestroyed => self.printer_list = null,
                .modelSelected => try self.select((try selection.from(self.base.object.sender())).selected),
            }
        }
    }
};

const Choices = struct {
    source: registry.SnapshotList,
    values: std.ArrayList(qt.QVariant) = .empty,
    fn deinit(self: *Choices) void {
        self.values.deinit(allocator);
        self.source.deinit();
    }
    fn first(self: Choices) qt.QObject {
        const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(self.values.items[0].constData().?))).*;
        return .{ .ptr = @ptrCast(address) };
    }
};
fn disconnect(entry: *?qt.QMetaObject__Connection) void {
    if (entry.*) |connection| {
        _ = qt.QObject.disconnect5(connection);
        connection.delete();
        entry.* = null;
    }
}
fn field(map: qt.QVariant, name: []const u8) !qt.QVariant {
    var values = map.toMap(allocator);
    defer {
        for (values.keys()) |key| allocator.free(key);
        for (values.values()) |value| value.delete();
        values.deinit(allocator);
    }
    return qt.QVariant.new3(values.get(name) orelse return error.NativeTemplateFieldUnavailable);
}
fn equal(a: qt.QVariant, b: qt.QVariant) bool {
    if (a.typeId() != b.typeId()) return false;
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}
fn identifier(machine: qt.QVariant) !qt.QVariant {
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    return @import("../../print_settings/resolver.zig").machineIdentifier(machine, diagnostic);
}
fn machineId(machine: qt.QVariant) !qt.QVariant {
    const value = try identifier(machine);
    defer value.delete();
    return field(value, "machine_type_id");
}
fn plainMachine(id: qt.QVariant) !qt.QVariant {
    const text = id.toString(allocator);
    defer allocator.free(text);
    const ids = qt.QVariant.new25(allocator, &.{text});
    defer ids.delete();
    const models = try qml.invoke(try native_context.pluginManager(), "qml_MachineTypeModelsFromMachineTypeIds(QStringList)", &.{ids});
    defer models.delete();
    const values = models.toList(allocator);
    defer {
        for (values) |value| value.delete();
        allocator.free(values);
    }
    for (values) |model| {
        const value = try identifier(model);
        defer value.delete();
        const capabilities = try field(value, "required_capabilities");
        defer capabilities.delete();
        const entries = capabilities.toStringList(allocator);
        defer {
            for (entries) |entry| allocator.free(entry);
            allocator.free(entries);
        }
        if (entries.len == 0) return qt.QVariant.new3(model);
    }
    return error.NativeTemplateMachineUnavailable;
}
