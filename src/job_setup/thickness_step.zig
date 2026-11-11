//! Native-backed thickness step, including model refresh and upstream signals.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const base = @import("step.zig");
const choices = @import("choices.zig");
const cards = @import("card.zig");
const selections = @import("selection.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);

pub fn register() !void {
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "LayerThicknessStep");
}
pub fn create(parent: qt.QObject, machine: qt.QVariant, material: []const u8, incoming: ?cards.Thickness, number: i32) !*Step {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(machine, material, incoming, number);
    const source = try native_context.printSettingRegistry();
    self.registry_connections[0] = qt.QObject.connect(source, "2customPrintSettingsChanged()", object, "1registryChanged()");
    self.registry_connections[1] = qt.QObject.connect(source, "2materialBasedPrintSettingsChanged()", object, "1registryChanged()");
    return self;
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits("LayerThicknessStep")) return error.ExpectedLayerThicknessStep;
    return Object.from(object);
}
pub const Step = struct {
    base: base.Step,
    model: ?*selections.Selection = null,
    model_exposed: bool = false,
    machine: ?qt.QVariant = null,
    material: ?[]const u8 = null,
    rebuilding: bool = false,
    model_connections: [2]?qt.QMetaObject__Connection = @splat(null),
    registry_connections: [2]?qt.QMetaObject__Connection = @splat(null),

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "layerThicknessSelectionModelChanged()", "selectionChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "modelSelectionChanged()", "modelCardClicked()", "registryChanged()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.delete();
        }
        const property = builder.addProperty32("layerThicknessSelectionModel", "LayerThicknessSelectionModel*", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object) };
        errdefer {
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{ .{ base.Field.short_title, "Layer Thickness" }, .{ base.Field.title, "Choose Layer Thickness" }, .{ base.Field.description, "Layer thickness affects both the speed and the Z-axis resolution of a print." } }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::LayerThicknessStep", entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        const half = qt.QVariant.new8(true);
        defer half.delete();
        try self.base.set(.half_width, half);
        const section = qt.QVariant.new4(@intFromEnum(base.Section.global_settings));
        defer section.delete();
        try self.base.set(.section, section);
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupLayerThicknessStep.qml");
        return self;
    }
    pub fn deinit(self: *Step) void {
        disconnect(&self.model_connections);
        disconnect(&self.registry_connections);
        if (self.machine) |machine| machine.delete();
        if (self.material) |material| allocator.free(material);
        self.base.release();
        allocator.destroy(self);
    }
    pub fn selected(self: *Step) ?cards.Thickness {
        const model = self.model orelse return null;
        const value = model.selected orelse return null;
        return if (value == .thickness) value.thickness else null;
    }
    pub fn configure(self: *Step, machine: qt.QVariant, material: []const u8, incoming: ?cards.Thickness, number: i32) !void {
        if (number < 0) return error.InvalidJobSetupStepNumber;
        if (self.rebuilding) return error.JobSetupStepRefreshInProgress;
        self.rebuilding = true;
        defer self.rebuilding = false;
        var committed = false;
        const machine_copy = qt.QVariant.new3(machine);
        errdefer if (!committed) machine_copy.delete();
        const material_copy = try allocator.dupe(u8, material);
        errdefer if (!committed) allocator.free(material_copy);
        const next = try choices.thicknesses(self.base.object, machine, material, incoming);
        errdefer if (!committed) next.object.delete();
        const metadata = try qml.invoke(try native_context.pluginManager(), "qml_getMachineTypeMetadata(PreForm::MachineTypeModel)", &.{machine});
        defer metadata.delete();
        const sls = try qml.gadgetProperty(metadata, "isSLSOrUnknown");
        defer sls.delete();
        const old = self.model;
        const before = self.selected();
        const exposed = self.model_exposed;
        disconnect(&self.model_connections);
        self.model = next;
        self.model_exposed = false;
        if (self.machine) |previous| previous.delete();
        if (self.material) |previous| allocator.free(previous);
        self.machine = machine_copy;
        self.material = material_copy;
        committed = true;
        self.model_connections[0] = qt.QObject.connect(next.object, "2selectionChanged()", self.base.object, "1modelSelectionChanged()");
        self.model_connections[1] = qt.QObject.connect(next.object, "2cardClicked()", self.base.object, "1modelCardClicked()");
        const number_value = qt.QVariant.new4(number);
        defer number_value.delete();
        try self.base.set(.number, number_value);
        try self.base.text(.learn_more, if (sls.toBool()) "" else "https://support.formlabs.com/s/article/Adjusting-layer-thickness");
        selections.retire(old, exposed);
        try self.updateSummary();
        self.emit(0);
        if (!same(before, self.selected())) self.emit(1);
    }
    fn emit(self: *Step, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, index, &args);
    }
    fn updateSummary(self: *Step) !void {
        const value = blk: {
            const selected_value = self.selected() orelse break :blk qt.QVariant.new24("");
            const pattern = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::LayerThicknessStep", if (selected_value == .adaptive) "Adaptive Layer Thickness" else "%1 Layer Thickness");
            defer allocator.free(pattern);
            if (selected_value == .adaptive) break :blk qt.QVariant.new24(pattern);
            for (self.model.?.cards.items) |card| {
                const choice = card.choice orelse continue;
                if (choice != .thickness or !choice.thickness.eql(selected_value)) continue;
                const title = card.values[@intFromEnum(cards.Field.title)].toString(allocator);
                defer allocator.free(title);
                const text = try std.mem.replaceOwned(u8, allocator, pattern, "%1", title);
                defer allocator.free(text);
                break :blk qt.QVariant.new24(text);
            }
            return error.ExpectedLayerThicknessCard;
        };
        defer value.delete();
        try self.base.setSummary(value);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            self.model_exposed = true;
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = if (self.model) |model| @ptrCast(model.object.ptr) else null;
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (index) {
            0, 1 => self.emit(index),
            2 => {
                try self.updateSummary();
                self.emit(1);
            },
            3 => self.base.emit(3),
            4 => if (!self.rebuilding) {
                if (self.machine) |machine| try self.configure(machine, self.material.?, self.selected(), self.base.number());
            },
            else => {},
        };
    }
};
fn same(left: ?cards.Thickness, right: ?cards.Thickness) bool {
    if (left) |value| return if (right) |other| value.eql(other) else false;
    return right == null;
}
fn disconnect(connections: []?qt.QMetaObject__Connection) void {
    for (connections) |*entry| if (entry.*) |connection| {
        _ = qt.QObject.disconnect5(connection);
        connection.delete();
        entry.* = null;
    };
}
