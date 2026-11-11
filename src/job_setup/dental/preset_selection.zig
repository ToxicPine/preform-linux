//! Immutable preset cards, UUID highlighting and shared-value selection state.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const presets = @import("../../presets/preset.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Selection);
const Type = qt.qmetatype_enums.Type;
const Signal = enum(i32) { selectionChanged, cardClicked, addPresetRequested, editPresetRequested, deletePresetRequested };
const Method = enum(i32) { qml_isCardSelected = std.enums.values(Signal).len, qml_selectCard, qml_deselectCurrentPreset, qml_editCard, qml_deleteCard };

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "PresetSelectionModel");
}
pub fn from(object: qt.QObject) !*Selection {
    if (!object.inherits(Selection.qt_class_name)) return error.ExpectedPresetSelectionModel;
    return Object.from(object);
}
pub fn create(parent: ?qt.QObject, values: qt.QVariant, selected: ?qt.QObject) !*Selection {
    _ = try @import("../../native/context.zig").library();
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    const input = values.toList(allocator);
    defer {
        for (input) |value| value.delete();
        allocator.free(input);
    }
    try self.items.ensureTotalCapacity(allocator, input.len);
    for (input) |value| {
        const meta = value.metaType();
        defer meta.delete();
        if (meta.flags() & qt.qmetatype_enums.TypeFlag.PointerToQObject == 0 or meta.sizeOf2() != @sizeOf(?*anyopaque))
            return error.ExpectedPreset;
        const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.ExpectedPreset;
        const snapshot = try presets.copy(object, .{ .ptr = @ptrCast(address) });
        self.items.appendAssumeCapacity(snapshot);
    }
    if (selected) |value| self.selected = try presets.copy(object, value);
    return self;
}

pub const Selection = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::PresetSelectionModel";
    object: qt.QObject,
    items: std.ArrayList(qt.QObject) = .empty,
    selected: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signature = @tagName(name) ++ switch (name) {
                .editPresetRequested, .deletePresetRequested => "(" ++ presets.pointer_name ++ ")",
                else => "()",
            };
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (std.enums.values(Method)) |name| {
            const signature = @tagName(name) ++ if (name == .qml_deselectCurrentPreset) "()" else "(" ++ presets.pointer_name ++ ")";
            const method = builder.addMethod2(signature, if (name == .qml_isCardSelected) "bool" else "void");
            if (name == .qml_isCardSelected) method.setConst();
            if (name != .qml_deselectCurrentPreset) method.setParameterNames(allocator, &.{"preset"});
            method.delete();
        }
        const list = builder.addProperty("presets", "QVariantList");
        list.setReadable(true);
        list.setWritable(false);
        list.setConstant(true);
        list.setEnumOrFlag(true);
        list.setDesignable(true);
        list.setStored(true);
        list.delete();
        const selected = builder.addProperty32("isPresetSelected", "bool", @intFromEnum(Signal.selectionChanged));
        selected.setReadable(true);
        selected.setWritable(false);
        selected.setDesignable(true);
        selected.setStored(true);
        selected.delete();
    }
    pub fn init(object: qt.QObject) !*Selection {
        const self = try allocator.create(Selection);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Selection) void {
        // The QObject owns the internal immutable snapshots as children.
        self.items.deinit(allocator);
        allocator.destroy(self);
    }
    pub fn choose(self: *Selection, candidate: ?qt.QObject) !void {
        if (self.selected) |current| {
            if (candidate) |value| if ((try presets.state(current)).sharesValue(try presets.state(value))) return;
        } else if (candidate == null) return;
        const next = if (candidate) |value| try presets.copy(self.object, value) else null;
        const previous = self.selected;
        self.selected = next;
        if (previous) |value| value.delete();
        self.emit(.selectionChanged);
    }
    fn isSelected(self: *Selection, candidate: ?qt.QObject) !bool {
        const value = candidate orelse return false;
        const current = self.selected orelse return false;
        const a = (try presets.state(current)).properties[0];
        const b = (try presets.state(value)).properties[0];
        const meta = a.metaType();
        defer meta.delete();
        return meta.equals(a.constData(), b.constData());
    }
    fn emit(self: *Selection, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn request(self: *Selection, signal: Signal, candidate: ?qt.QObject) void {
        var address = if (candidate) |value| value.ptr else null;
        var args = [_]?*anyopaque{ null, @ptrCast(&address) };
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn snapshots(self: *Selection) !qt.QVariant {
        var objects: std.ArrayList(qt.QObject) = .empty;
        defer objects.deinit(allocator);
        errdefer for (objects.items) |value| value.delete();
        try objects.ensureTotalCapacity(allocator, self.items.items.len);
        const values = try allocator.alloc(qt.QVariant, self.items.items.len);
        defer allocator.free(values);
        var count: usize = 0;
        defer for (values[0..count]) |value| value.delete();
        const meta = qt.QMetaType.fromName(presets.pointer_name);
        defer meta.delete();
        for (self.items.items, 0..) |value, index| {
            const object = try presets.copy(null, value);
            objects.appendAssumeCapacity(object);
            qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            var address = object.ptr;
            values[index] = qt.QVariant.new44(meta, @ptrCast(&address));
            count += 1;
        }
        return qt.QVariant.new20(values);
    }
    pub fn dispatch(self: *Selection, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (index == 1) {
                qml.arg(bool, args, 0).* = self.selected != null;
            } else {
                const value = try self.snapshots();
                defer value.delete();
                qt.QMetaType.destruct(Type.QVariantList, args[0].?);
                _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, value.constData());
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                Object.emit(self.object, index, args[0..if (signal == .editPresetRequested or signal == .deletePresetRequested) 2 else 1]);
                return;
            }
            const method: Method = @enumFromInt(index);
            const pointer = if (method == .qml_deselectCurrentPreset) null else qml.arg(?*anyopaque, args, 1).*;
            const candidate: ?qt.QObject = if (pointer) |address| .{ .ptr = @ptrCast(address) } else null;
            switch (method) {
                .qml_isCardSelected => if (args[0]) |result| {
                    @as(*bool, @ptrCast(result)).* = try self.isSelected(candidate);
                },
                .qml_selectCard => {
                    try self.choose(candidate);
                    self.emit(.cardClicked);
                },
                .qml_deselectCurrentPreset => try self.choose(null),
                .qml_editCard => self.request(.editPresetRequested, candidate),
                .qml_deleteCard => self.request(.deletePresetRequested, candidate),
            }
        }
    }
};
