//! Original flat tree model contract and its ordered UUID expansion state.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("object.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Model);
pub const Id = [16]u8;
const Method = enum(i32) { expansionChanged, qml_expandElement, qml_collapseElement };

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "ShallowTreeViewModel");
}

pub const Model = struct {
    pub const qt_class_name = "PreForm::QtUtils::ShallowTreeViewModel";
    pub const qt_empty_base_class_name = "PreForm::QtUtils::AssignableListModel";
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    expanded: std.ArrayList(Id) = .empty,
    refresh: *const fn (qt.QObject) anyerror!void,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const descriptor = if (method == .expansionChanged)
                builder.addSignal("expansionChanged()")
            else
                builder.addMethod2(@tagName(method) ++ "(QVariant)", "void");
            if (method != .expansionChanged) descriptor.setParameterNames(allocator, &.{"id"});
            descriptor.delete();
        }
    }
    pub fn initialize(object: qt.QObject, refresh: *const fn (qt.QObject) anyerror!void) Model {
        return .{ .object = object, .refresh = refresh };
    }
    pub fn init(_: qt.QObject) !*Model {
        return error.TreeModelRequiresDerivedImplementation;
    }
    pub fn deinit(self: *Model) void {
        self.expanded.deinit(allocator);
    }
    pub fn isExpanded(self: *const Model, id: Id) bool {
        return self.expansionIndex(id) != null;
    }
    fn expansionIndex(self: *const Model, id: Id) ?usize {
        for (self.expanded.items, 0..) |candidate, index| {
            if (std.mem.eql(u8, &id, &candidate)) return index;
        }
        return null;
    }
    fn emit(self: *Model) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.expansionChanged), &args);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        if (method == .expansionChanged) {
            self.emit();
            return;
        }
        const value = qt.QVariant{ .ptr = @ptrCast(args[1].?) };
        const uuid = value.toUuid();
        defer uuid.delete();
        // QVariant::value<QUuid> in upstream also yields the null UUID when
        // conversion fails. Preserve that behavior, including idempotence.
        const id = @as(*const Id, @ptrCast(@alignCast(uuid.ptr))).*;
        const found = self.expansionIndex(id);
        if (method == .qml_expandElement and found == null) {
            try self.expanded.append(allocator, id);
        } else if (method == .qml_collapseElement and found != null) {
            _ = self.expanded.orderedRemove(found.?);
        } else return;
        // Consumers rebuild visible rows before notifying expansion observers.
        try self.refresh(self.object);
        self.emit();
    }
};
