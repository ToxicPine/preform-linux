//! Custom-preset step: UUID selection and independently owned card models.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const presets = @import("../../presets/preset.zig");
const registry = @import("../../presets/registry.zig");
const selection = @import("preset_selection.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
const Signal = enum(i32) {
    selectionChanged,
    isPresetSelectedChanged,
    presetSelectionModelChanged,
    addPresetRequested,
    editPresetRequested,
    deletePresetRequested,
};
const Slot = enum(i32) { registryDestroyed = std.enums.values(Signal).len, modelSelected };

pub fn register() !void {
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "SelectPresetStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits(Step.qt_class_name)) return error.ExpectedSelectPresetStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, source: ?qt.QObject, selected: ?qt.QObject, number: i32) !*Step {
    _ = try @import("../../native/context.zig").library();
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
    pub const qt_class_name = "PreForm::UI::JobSetup::SelectPresetStep";
    pub const Base = base.Object;
    base: base.Step,
    source: ?qt.QObject = null,
    source_connection: ?qt.QMetaObject__Connection = null,
    selected: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ switch (name) {
                .editPresetRequested, .deletePresetRequested => "(" ++ presets.pointer_name ++ ")",
                else => "()",
            });
            signal.delete();
        }
        inline for (std.enums.values(Slot)) |name| {
            const slot = builder.addSlot(@tagName(name) ++ "()");
            slot.setAccess(qt.qmetaobject_enums.Access.Private);
            slot.delete();
        }
        const property = builder.addProperty32("presetSelectionModel", selection.Selection.qt_class_name ++ "*", @intFromEnum(Signal.presetSelectionModelChanged));
        property.setReadable(true);
        property.setWritable(false);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object) };
        errdefer {
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{
            .{ base.Field.short_title, "Preset" },
            .{ base.Field.title, "Choose Preset" },
            .{ base.Field.description, "Choose a preset for a specific indication, or set up a different job without a preset." },
        }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, qt_class_name, entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupPresetStep.qml");
        return self;
    }
    pub fn deinit(self: *Step) void {
        self.disconnectRegistry();
        self.base.release();
        allocator.destroy(self);
    }
    fn disconnectRegistry(self: *Step) void {
        if (self.source_connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
            self.source_connection = null;
        }
    }
    pub fn setRegistry(self: *Step, source: ?qt.QObject) !void {
        if (source) |value| if (!value.inherits(registry.Registry.qt_class_name)) return error.ExpectedPresetRegistry;
        if (self.source) |current| {
            if (source) |value| if (current.ptr == value.ptr) return;
        } else if (source == null) return;
        self.disconnectRegistry();
        self.source = source;
        if (source) |value| self.source_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.base.object, "1registryDestroyed()");
        self.emit(.presetSelectionModelChanged);
    }
    pub fn select(self: *Step, candidate: ?qt.QObject) !void {
        if (self.selected) |current| {
            if (candidate) |value| {
                const a = (try presets.state(current)).properties[0];
                const b = (try presets.state(value)).properties[0];
                const meta = a.metaType();
                defer meta.delete();
                if (meta.equals(a.constData(), b.constData())) return;
            }
        } else if (candidate == null) return;
        const next = if (candidate) |value| try presets.copy(self.base.object, value) else null;
        var committed = false;
        errdefer if (!committed) if (next) |value| value.delete();
        const summary = if (next) |value| qt.QVariant.new3((try presets.state(value)).properties[2]) else qt.QVariant.new24("");
        defer summary.delete();
        const previous = self.selected;
        self.selected = next;
        committed = true;
        if (previous) |value| value.delete();
        try self.base.setSummary(summary);
        self.emit(.presetSelectionModelChanged);
        self.emit(.selectionChanged);
        if ((previous == null) != (next == null)) self.emit(.isPresetSelectedChanged);
    }
    fn model(self: *Step) !?*selection.Selection {
        const source = self.source orelse return null;
        const snapshots = try registry.SnapshotList.init(source, .custom);
        defer snapshots.deinit();
        const values = snapshots.variant();
        defer values.delete();
        const next = try selection.create(null, values, self.selected);
        errdefer next.object.delete();
        const object = self.base.object;
        inline for (.{
            .{ "2selectionChanged()", "1modelSelected()" },
            .{ "2cardClicked()", "2cardClicked()" },
            .{ "2addPresetRequested()", "2addPresetRequested()" },
            .{ "2editPresetRequested(" ++ presets.pointer_name ++ ")", "2editPresetRequested(" ++ presets.pointer_name ++ ")" },
            .{ "2deletePresetRequested(" ++ presets.pointer_name ++ ")", "2deletePresetRequested(" ++ presets.pointer_name ++ ")" },
        }) |connection| {
            const handle = qt.QObject.connect(next.object, connection[0], object, connection[1]);
            handle.delete();
        }
        // Original QML retains outgoing models during StackView transitions.
        qt.QJSEngine.setObjectOwnership(next.object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return next;
    }
    fn emit(self: *Step, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            const next = try self.model();
            qml.arg(?*anyopaque, args, 0).* = if (next) |value| @ptrCast(value.object.ptr) else null;
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                Object.emit(self.base.object, index, args[0..if (signal == .editPresetRequested or signal == .deletePresetRequested) 2 else 1]);
                return;
            }
            switch (@as(Slot, @enumFromInt(index))) {
                // Match QPointer: expiry clears the pointer without a change signal.
                .registryDestroyed => self.source = null,
                .modelSelected => try self.select((try selection.from(self.base.object.sender())).selected),
            }
        }
    }
};
