//! Original history filters on Qt's real proxy, preserving source-row roles.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const values = @import("data.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Field = enum(i32) { userId, showOnlyMyPrints, showOnlyUnvotedPrints };

pub fn register() !void {
    try Object.register("UI", "FilteredPrintHistory");
}
const Model = struct {
    pub const qt_class_name = "PreForm::UI::PrintHistory::FilteredPrintHistory";
    pub const qt_base: qml.QtBaseKind = .sort_filter_model;
    object: qt.QObject,
    user_id: i32 = 0,
    only_mine: bool = false,
    only_unvoted: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Field)) |field| {
            const signal = builder.addSignal(@tagName(field) ++ "Changed()");
            signal.delete();
            const property = builder.addProperty32(@tagName(field), if (field == .userId) "int" else "bool", @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(true);
            property.setStdCppSet(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        self.qtModel().onFilterAcceptsRow(accepts);
        return self;
    }
    pub fn deinit(self: *Model) void {
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QSortFilterProxyModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    fn emit(self: *Model, field: Field) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(field), &args);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        const field: Field = @enumFromInt(index);
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (field) {
            .userId => qml.arg(i32, args, 0).* = self.user_id,
            .showOnlyMyPrints => qml.arg(bool, args, 0).* = self.only_mine,
            .showOnlyUnvotedPrints => qml.arg(bool, args, 0).* = self.only_unvoted,
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            switch (field) {
                .userId => {
                    const value = qml.arg(i32, args, 0).*;
                    if (self.user_id == value) return;
                    self.user_id = value;
                },
                .showOnlyMyPrints, .showOnlyUnvotedPrints => {
                    const value = qml.arg(bool, args, 0).*;
                    const destination = if (field == .showOnlyMyPrints) &self.only_mine else &self.only_unvoted;
                    if (destination.* == value) return;
                    destination.* = value;
                },
            }
            self.qtModel().invalidateFilter();
            self.emit(field);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) self.emit(field);
    }
    fn accepts(proxy: qt.QSortFilterProxyModel, row: i32, parent: qt.QModelIndex) callconv(.c) bool {
        const self = Object.from(.{ .ptr = @ptrCast(proxy.ptr) });
        const source = proxy.sourceModel();
        if (source.ptr == null) return false;
        const index = source.index(row, 0, parent);
        defer index.delete();
        const value = source.data(index, 257);
        defer value.delete();
        if (self.only_mine and values.preform_history_user_id(value) != self.user_id) return false;
        if (!self.only_unvoted) return true;
        if (!std.mem.eql(u8, value.typeName(), values.class_name)) return true;
        const status = qml.gadgetProperty(value, "printStatus") catch return false;
        defer status.delete();
        return status.toInt() == @intFromEnum(values.Status.NoVote);
    }
};
