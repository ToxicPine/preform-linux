//! Original material-step contract with native catalog refresh and selection.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const selection = @import("selection.zig");
const policy = @import("policy.zig");
const versions = @import("version.zig");
const Identity = @import("identity.zig").Identity;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
const Type = qt.qmetatype_enums.Type;

pub fn register() !void {
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "SelectMaterialStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits("SelectMaterialStep")) return error.ExpectedSelectMaterialStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, machine: qt.QVariant, incoming: Identity, dental: bool, filters: qt.QVariant, number: i32) !*Step {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(machine, incoming, dental, filters, number);
    return self;
}
pub const Step = struct {
    base: base.Step,
    model: ?*selection.Selection = null,
    model_exposed: bool = false,
    machine: ?qt.QVariant = null,
    filters: qt.QVariant,
    dental: bool = false,
    rebuilding: bool = false,
    model_connections: [3]?qt.QMetaObject__Connection = @splat(null),
    registry_connections: [2]?qt.QMetaObject__Connection = @splat(null),

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "materialSelectionModelChanged()", "selectionChanged()", "materialCategoryFiltersChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "modelSelectionChanged()", "modelCardClicked()", "registryChanged()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.delete();
        }
        inline for (.{ .{ "materialSelectionModel", "MaterialSelectionModel*", 0 }, .{ "materialCategoryFilters", "QStringList", 2 } }) |field| {
            const property = builder.addProperty32(field[0], field[1], field[2]);
            property.setReadable(true);
            property.setWritable(false);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object), .filters = qt.QVariant.new25(allocator, &.{}) };
        errdefer {
            self.filters.delete();
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{ .{ base.Field.short_title, "Material" }, .{ base.Field.title, "Choose Material" }, .{ base.Field.description, "Choose the material you would like to print with." } }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::SelectMaterialStep", entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        const section = qt.QVariant.new4(@intFromEnum(base.Section.global_settings));
        defer section.delete();
        try self.base.set(.section, section);
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupMaterialStep.qml");
        return self;
    }
    pub fn ready(self: *Step) !void {
        if (native_context.printSettingRegistry()) |source| {
            self.registry_connections = .{
                qt.QObject.connect(source, "2customPrintSettingsChanged()", self.base.object, "1registryChanged()"),
                qt.QObject.connect(source, "2materialBasedPrintSettingsChanged()", self.base.object, "1registryChanged()"),
            };
        } else |_| {}
    }
    pub fn deinit(self: *Step) void {
        disconnect(&self.model_connections);
        disconnect(&self.registry_connections);
        if (self.machine) |machine| machine.delete();
        self.filters.delete();
        self.base.release();
        allocator.destroy(self);
    }
    pub fn selected(self: *Step) qt.QVariant {
        return if (self.model) |model| model.selectedCode() else qt.QVariant.new24("");
    }
    /// Filters are supplied by the owning controller's machine/workspace policy.
    pub fn configure(self: *Step, machine: qt.QVariant, incoming: Identity, dental: bool, filters: qt.QVariant, number: i32) !void {
        if (number < 0) return error.InvalidJobSetupStepNumber;
        if (filters.typeId() != Type.QStringList) return error.InvalidMaterialCategoryFilters;
        if (self.rebuilding) return error.JobSetupStepRefreshInProgress;
        self.rebuilding = true;
        defer self.rebuilding = false;
        var committed = false;
        const machine_copy = qt.QVariant.new3(machine);
        errdefer if (!committed) machine_copy.delete();
        const filters_copy = qt.QVariant.new3(filters);
        errdefer if (!committed) filters_copy.delete();
        const retained_name = if (incoming.name == null and self.model != null)
            try self.model.?.materialName(incoming.code)
        else
            null;
        defer if (retained_name) |name| name.delete();
        const next = try policy.create(self.base.object, machine, dental, .{ .code = incoming.code, .name = incoming.name orelse retained_name });
        errdefer if (!committed) next.object.delete();
        const before = self.selected();
        defer before.delete();
        const filters_meta = filters.metaType();
        defer filters_meta.delete();
        const filters_changed = !filters_meta.equals(self.filters.constData(), filters.constData());
        const old = self.model;
        const exposed = self.model_exposed;
        disconnect(&self.model_connections);
        self.model = next;
        self.model_exposed = false;
        if (self.machine) |previous| previous.delete();
        self.filters.delete();
        self.machine = machine_copy;
        self.filters = filters_copy;
        self.dental = dental;
        committed = true;
        self.model_connections[0] = qt.QObject.connect(next.object, "2cardsSelectionChanged()", self.base.object, "1modelSelectionChanged()");
        self.model_connections[1] = qt.QObject.connect(next.object, "2cardClicked()", self.base.object, "1modelCardClicked()");
        self.model_connections[2] = qt.QObject.connect(next.object, "2forceRefresh()", self.base.object, "1registryChanged()");
        const number_value = qt.QVariant.new4(number);
        defer number_value.delete();
        try self.base.set(.number, number_value);
        if (old) |model| {
            if (exposed) {
                model.object.setParent(qt.QObject{ .ptr = null });
                qt.QJSEngine.setObjectOwnership(model.object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            } else model.object.delete();
        }
        try self.updateSummary();
        if (filters_changed) self.emit(2);
        self.emit(0);
        const after = self.selected();
        defer after.delete();
        if (!versions.sameCode(before, after)) self.emit(1);
    }
    fn emit(self: *Step, index: i32) void {
        var arguments = [_]?*anyopaque{null};
        Object.emit(self.base.object, index, &arguments);
    }
    fn updateSummary(self: *Step) !void {
        const code = self.selected();
        defer code.delete();
        const value = if (self.model) |model| (try model.materialNameWithVersion(code)) orelse qt.QVariant.new24("") else qt.QVariant.new24("");
        defer value.delete();
        try self.base.setSummary(value);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (index == 0) {
                self.model_exposed = true;
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = if (self.model) |model| @ptrCast(model.object.ptr) else null;
            } else if (index == 1) {
                qt.QMetaType.destruct(Type.QStringList, args[0].?);
                _ = qt.QMetaType.construct(Type.QStringList, args[0].?, self.filters.constData());
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (index) {
            0, 1, 2 => self.emit(index),
            3 => {
                try self.updateSummary();
                self.emit(1);
            },
            4 => self.base.emit(3),
            5 => if (!self.rebuilding) {
                if (self.machine) |machine| {
                    const code = self.selected();
                    defer code.delete();
                    try self.configure(machine, .{ .code = code }, self.dental, self.filters, self.base.number());
                }
            },
            else => {},
        };
    }
};
fn disconnect(connections: []?qt.QMetaObject__Connection) void {
    for (connections) |*entry| if (entry.*) |connection| {
        _ = qt.QObject.disconnect5(connection);
        connection.delete();
        entry.* = null;
    };
}
