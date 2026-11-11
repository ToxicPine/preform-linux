//! Printer selection over the SDK's live printers and native machine identities.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const types = @import("types.zig");
const catalog = @import("../../printers/types.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(Step);

pub fn register() !void {
    try base.register();
    // SDK value-container descriptors are registered lazily by their original
    // properties. Materialize this one before building the derived metadata.
    if (native_context.pluginManager()) |manager| {
        const machines = manager.property("machineTypes");
        defer machines.delete();
        if (!std.mem.eql(u8, machines.typeName(), "QList<PreForm::MachineTypeModel>")) return error.ExpectedMachineTypeModelList;
        const library = try native_context.library();
        const registry = @import("server_registry");
        // Native enum/value descriptors must be available even when the
        // controller is the first consumer of the printer-type catalog.
        inline for (.{ registry.lifecycle.printer_name_type, registry.objects.machine_model.meta_type }) |offset| {
            if (@import("../../qt/abi.zig").preform_register_meta_type(library.pointer(*const anyopaque, offset)) <= 0)
                return error.PrinterTypeRegistrationFailed;
        }
    } else |_| {}
    try Object.registerUncreatable("UI.JobSetup", "SelectPrinterStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits("SelectPrinterStep")) return error.ExpectedSelectPrinterStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, source: qt.QObject, machines: qt.QVariant, machine: qt.QVariant, printer: qt.QVariant, number: i32) !*Step {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(source, machines, machine, printer, number);
    return self;
}
fn pointer(value: qt.QVariant) ?qt.QObject {
    const copy = qt.QVariant.new3(value);
    defer copy.delete();
    if (!copy.convert2(Type.QObjectStar)) return null;
    const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(copy.constData().?))).* orelse return null;
    return .{ .ptr = @ptrCast(address) };
}
fn printerObject(value: qt.QVariant) !qt.QObject {
    const object = pointer(value) orelse return error.ExpectedNativePrinter;
    if (!object.inherits("PreForm::Printer::I_Printer")) return error.ExpectedNativePrinter;
    return object;
}
fn virtualPrinter(machine: qt.QVariant) !qt.QVariant {
    const root_value = (try native_context.pluginManager()).property("printersListModel");
    defer root_value.delete();
    const root = pointer(root_value) orelse return error.NativePrintersListUnavailable;
    const model = qt.QAbstractItemModel{ .ptr = @ptrCast(root.ptr) };
    var roles = model.roleNames(allocator);
    defer {
        var iterator = roles.valueIterator();
        while (iterator.next()) |name| allocator.free(name.*);
        roles.deinit(allocator);
    }
    var role: ?i32 = null;
    var iterator = roles.iterator();
    while (iterator.next()) |entry| if (std.mem.eql(u8, entry.value_ptr.*, "object")) {
        role = entry.key_ptr.*;
        break;
    };
    const object_role = role orelse return error.NativePrinterObjectRoleUnavailable;
    const parent = qt.QModelIndex.new3();
    defer parent.delete();
    var row: i32 = 0;
    while (row < model.rowCount(parent)) : (row += 1) {
        const index = model.index(row, 0, parent);
        defer index.delete();
        const value = model.data(index, object_role);
        errdefer value.delete();
        const printer = try printerObject(value);
        const is_virtual = printer.property("isVirtual");
        defer is_virtual.delete();
        const candidate = printer.property("machineTypeModel");
        defer candidate.delete();
        if (is_virtual.toBool() and catalog.sameMachine(machine, candidate)) return value;
        value.delete();
    }
    return error.NativeVirtualPrinterUnavailable;
}
fn disconnect(connections: []?qt.QMetaObject__Connection) void {
    for (connections) |*entry| if (entry.*) |connection| {
        _ = qt.QObject.disconnect5(connection);
        connection.delete();
        entry.* = null;
    };
}
fn contains(machines: qt.QVariant, machine: qt.QVariant) bool {
    const values = machines.toList(allocator);
    defer allocator.free(values);
    defer for (values) |value| value.delete();
    for (values) |value| if (catalog.sameMachine(machine, value)) return true;
    return false;
}

pub const Step = struct {
    base: base.Step,
    model: ?*types.Model = null,
    source: ?qt.QObject = null,
    machines: ?qt.QVariant = null,
    scene_machine: ?qt.QVariant = null,
    selected: qt.QVariant,
    rebuilding: bool = false,
    connections: [4]?qt.QMetaObject__Connection = @splat(null),
    printer_connections: [1]?qt.QMetaObject__Connection = @splat(null),

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "selectedPrinterChanged()", "selectedPrinterTypeChanged()", "printerTypeForSceneChanged()", "filterablePrinterTypesModelChanged()", "requestLogin()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        const search = builder.addSlot("qml_updateNameFilterInPrinterListModel(QString)");
        search.delete();
        inline for (.{ "qml_selectPrinterType(QVariant)", "requestNewMachineTypeForScene(PreForm::MachineTypeModel)" }) |signature| {
            const method = builder.addMethod2(signature, "void");
            method.delete();
        }
        inline for (.{ "modelSelectionChanged()", "sourceChanged()", "sourceDestroyed()", "printerDestroyed()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.delete();
        }
        inline for (.{
            .{ "filterablePrinterTypes", types.Model.qt_class_name ++ "*", -1 },
            .{ "supportedMachineTypes", "QList<PreForm::MachineTypeModel>", 1 },
            .{ "isShowAllSelected", "bool", 1 },
            .{ "selectedPrinter", "QObject*", 0 },
            .{ "selectedPrinterTypeModel", "QVariantMap", 1 },
        }, 0..) |field, index| {
            const meta = qt.QMetaType.fromName(field[1]);
            defer meta.delete();
            const property = builder.addProperty4(field[0], field[1], meta, field[2]);
            property.setReadable(true);
            property.setWritable(index == 3);
            property.setConstant(index == 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object), .selected = qt.QVariant.new() };
        errdefer {
            self.selected.delete();
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{ .{ base.Field.short_title, "Printer" }, .{ base.Field.title, "Choose Printer" }, .{ base.Field.description, "Choose a printer now, or set the printer type to finalize your choice of printer only when uploading the job." } }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::SelectPrinterStep", entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupPrinterStep.qml");
        return self;
    }
    pub fn deinit(self: *Step) void {
        disconnect(&self.connections);
        disconnect(&self.printer_connections);
        if (self.machines) |value| value.delete();
        if (self.scene_machine) |value| value.delete();
        self.selected.delete();
        self.base.release();
        allocator.destroy(self);
    }
    fn emit(self: *Step, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, index, &args);
    }
    pub fn machine(self: *Step) qt.QVariant {
        return if (self.scene_machine) |value| qt.QVariant.new3(value) else qt.QVariant.new();
    }
    fn supportedMachines(self: *Step) !qt.QVariant {
        if (!self.model.?.isShowAll()) return self.model.?.machineList();
        // Show All broadens the device list, but retains the current scene's
        // machine as the supported-machine value used by the step contract.
        var values = [_]qt.QVariant{self.scene_machine.?};
        const list = qt.QVariant.new20(&values);
        defer list.delete();
        return catalog.machineList(list);
    }
    pub fn configure(self: *Step, source: qt.QObject, machines: qt.QVariant, scene: qt.QVariant, incoming: qt.QVariant, number: i32) !void {
        if (self.rebuilding) return error.JobSetupStepRefreshInProgress;
        if (number < 0) return error.InvalidJobSetupStepNumber;
        if (!source.inherits("PreForm::UI::ListModels::JobSetupPrintersListModel")) return error.ExpectedJobSetupPrintersListModel;
        if (!std.mem.eql(u8, machines.typeName(), "QList<PreForm::MachineTypeModel>")) return error.ExpectedMachineTypeModelList;
        if (!contains(machines, scene)) return error.UnsupportedSceneMachine;
        self.rebuilding = true;
        defer self.rebuilding = false;
        const name = try catalog.nameForMachine(scene);
        defer name.delete();
        const candidate = try types.create(self.base.object, source, machines, name);
        var adopted = false;
        defer if (!adopted) candidate.object.delete();
        if (candidate.selectionIndex() < 0) return error.UnsupportedSceneMachine;
        const printer = if (pointer(incoming) != null) value: {
            const object = try printerObject(incoming);
            const model = object.property("machineTypeModel");
            defer model.delete();
            const cloud_queue = object.property("isCloudQueue");
            defer cloud_queue.delete();
            if (!cloud_queue.toBool() and !candidate.supports(model)) return error.UnsupportedSelectedPrinter;
            break :value qt.QVariant.new3(incoming);
        } else try virtualPrinter(scene);
        defer printer.delete();
        const next_machines = qt.QVariant.new3(machines);
        const next_scene = qt.QVariant.new3(scene);
        const scene_changed = if (self.scene_machine) |previous| !catalog.sameMachine(previous, scene) else true;
        const type_changed = if (self.model) |model| model.selected != candidate.selected else true;
        disconnect(&self.connections);
        if (self.model) |model| model.replaceFrom(candidate) else {
            // Keep the same model QObject for the lifetime of this step.
            self.model = candidate;
            adopted = true;
        }
        if (self.machines) |previous| previous.delete();
        if (self.scene_machine) |previous| previous.delete();
        self.machines = next_machines;
        self.scene_machine = next_scene;
        self.source = source;
        const object = self.base.object;
        self.connections[0] = qt.QObject.connect(self.model.?.object, "2selectedPrinterTypeNameChanged()", object, "1modelSelectionChanged()");
        self.connections[1] = qt.QObject.connect(source, "2destroyed()", object, "1sourceDestroyed()");
        self.connections[2] = qt.QObject.connect(source, "2rowCountChanged()", object, "1sourceChanged()");
        if (source.metaObject().indexOfSignal("nameFilterChanged()") >= 0)
            self.connections[3] = qt.QObject.connect(source, "2nameFilterChanged()", object, "1sourceChanged()");
        self.setPrinter(printer);
        const step_number = qt.QVariant.new4(number);
        defer step_number.delete();
        try self.base.set(.number, step_number);
        self.emit(3);
        if (type_changed) self.emit(1);
        if (scene_changed) self.emit(2);
    }
    fn setPrinter(self: *Step, value: qt.QVariant) void {
        const old = pointer(self.selected);
        const next = pointer(value);
        if (if (old) |object| if (next) |other| object.ptr == other.ptr else false else next == null) return;
        disconnect(&self.printer_connections);
        self.selected.delete();
        self.selected = qt.QVariant.new3(value);
        if (next) |object| self.printer_connections[0] = qt.QObject.connect(object, "2destroyed()", self.base.object, "1printerDestroyed()");
        self.emit(0);
    }
    fn requestScene(self: *Step, value: qt.QVariant) !void {
        const available = self.machines orelse return error.ExpectedConfiguredPrinterStep;
        if (!contains(available, value)) return error.UnsupportedSceneMachine;
        if (self.scene_machine) |previous| {
            if (catalog.sameMachine(previous, value)) return;
            previous.delete();
        }
        self.scene_machine = qt.QVariant.new3(value);
        self.emit(2);
    }
    fn selectType(self: *Step) !void {
        if (self.rebuilding) return;
        const model = self.model orelse return error.ExpectedConfiguredPrinterStep;
        if (model.selectionIndex() < 0) return error.InvalidPrinterTypeSelection;
        if (!model.isShowAll()) {
            const scene = try model.selectedMachine();
            defer scene.delete();
            const current = pointer(self.selected);
            const keep = if (current) |printer| value: {
                const cloud_queue = printer.property("isCloudQueue");
                defer cloud_queue.delete();
                if (cloud_queue.toBool()) {
                    const supported = try model.machineList();
                    defer supported.delete();
                    break :value try catalog.queueHasAnyPresent(printer, supported);
                }
                const actual = printer.property("machineTypeModel");
                defer actual.delete();
                break :value model.supports(actual);
            } else false;
            const fallback = if (!keep) try virtualPrinter(scene) else qt.QVariant.new3(self.selected);
            defer fallback.delete();
            try self.requestScene(scene);
            self.setPrinter(fallback);
        }
        self.emit(1);
    }
    fn selectPrinter(self: *Step, value: qt.QVariant) !void {
        const object = pointer(value) orelse return;
        if (!object.inherits("PreForm::Printer::I_Printer")) return error.ExpectedNativePrinter;
        const model = self.model orelse return error.ExpectedConfiguredPrinterStep;
        const cloud_queue = object.property("isCloudQueue");
        defer cloud_queue.delete();
        if (cloud_queue.toBool()) {
            const supported = try self.supportedMachines();
            defer supported.delete();
            if (try model.queuePrinterType(object, supported)) |name| {
                defer name.delete();
                try model.select(name);
            }
            // CLQU is the queue's transport identity, never a scene machine.
            self.setPrinter(value);
            return;
        }
        const actual = object.property("machineTypeModel");
        defer actual.delete();
        if (!contains(self.machines orelse return error.ExpectedConfiguredPrinterStep, actual)) return error.UnsupportedSelectedPrinter;
        const is_virtual = object.property("isVirtual");
        defer is_virtual.delete();
        if (model.isShowAll() and is_virtual.toBool()) {
            // Upstream ignores a virtual printer from another family in Show All.
            const current_name = try catalog.nameForMachine(self.scene_machine.?);
            defer current_name.delete();
            const actual_name = try catalog.nameForMachine(actual);
            defer actual_name.delete();
            if (current_name.toInt() != actual_name.toInt()) return;
        }
        if (!model.isShowAll() and !model.supports(actual)) {
            const name = try catalog.nameForMachine(actual);
            defer name.delete();
            try model.select(name);
        }
        self.setPrinter(value);
        if (!is_virtual.toBool()) try self.requestScene(actual);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (index == 0) {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = if (self.model) |model| @ptrCast(model.object.ptr) else null;
                return;
            }
            if (index == 3) {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = if (pointer(self.selected)) |object| @ptrCast(object.ptr) else null;
                return;
            }
            const value = switch (index) {
                1 => try self.supportedMachines(),
                2 => qt.QVariant.new8(self.model.?.isShowAll()),
                4 => try self.model.?.snapshot(self.model.?.selectionIndex()),
                else => return,
            };
            defer value.delete();
            const value_type = value.typeId();
            qt.QMetaType.destruct(value_type, args[0].?);
            _ = qt.QMetaType.construct(value_type, args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 3) {
            const value = qml.variant(Type.QObjectStar, args[0].?);
            defer value.delete();
            try self.selectPrinter(value);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (index) {
            0...4 => self.emit(index),
            5 => if (self.source) |source| {
                const value = qml.variant(Type.QString, args[1].?);
                defer value.delete();
                if (!source.setProperty("nameFilter", value)) return error.NativePrinterSearchFailed;
            },
            6 => try self.model.?.select(.{ .ptr = @ptrCast(args[1].?) }),
            7 => {
                const meta = qt.QMetaType.fromName("PreForm::MachineTypeModel");
                defer meta.delete();
                const value = qml.variant(meta.id(), args[1].?);
                defer value.delete();
                try self.requestScene(value);
            },
            8 => try self.selectType(),
            9 => if (!self.rebuilding) {
                if (self.source) |source| {
                    try self.model.?.configure(source, self.machines.?);
                    self.emit(3);
                }
            },
            10 => {
                disconnect(self.connections[1..]);
                self.source = null;
            },
            11 => {
                disconnect(&self.printer_connections);
                self.selected.delete();
                self.selected = qt.QVariant.new();
                self.emit(0);
            },
            else => {},
        };
    }
};
