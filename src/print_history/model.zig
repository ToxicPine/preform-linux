//! Incremental Dashboard print history, immutable row snapshots and voting.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const registry = @import("server_registry");
const values = @import("data.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const dashboard_class = "PreForm::WebDashboard::DashboardConnectionManager";
const Field = enum(i32) { dashboardConnectionManager, hasPrintsToShow, unvotedPrints };
const Signal = enum(i32) { hasPrintsToShowChanged, unvotedPrintsChanged };
const Method = enum(i32) {
    parsePrintHistoryFromJson = std.enums.values(Signal).len,
    parseVoteForPrintReply,
    voteThumbsUp,
    voteThumbsDown,
    managerDestroyed,
    updateHistoryEnabled,
};
extern fn preform_history_send_vote(usize, qt.QObject, *const anyopaque, *const anyopaque, *const anyopaque) callconv(.c) c_int;

pub fn register() !void {
    try values.register();
    try Object.register("UI", "PrintHistory");
    try @import("proxy.zig").register();
}
pub const Model = struct {
    pub const qt_class_name = "PreForm::UI::PrintHistory::PrintHistory";
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    manager: ?qt.QObject = null,
    subscriptions: [4]?qt.QMetaObject__Connection = @splat(null),
    rows: std.ArrayList(values.Row) = .empty,
    unvoted: i32 = 0,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ switch (method) {
                .parsePrintHistoryFromJson => "(QJsonArray)",
                .parseVoteForPrintReply => "(QJsonObject)",
                .voteThumbsUp, .voteThumbsDown => "(int)",
                else => "()",
            };
            const descriptor = if (method == .voteThumbsUp or method == .voteThumbsDown) builder.addMethod2(signature, "void") else builder.addSlot(signature);
            if (method != .voteThumbsUp and method != .voteThumbsDown) descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), switch (field) {
                .dashboardConnectionManager => dashboard_class ++ "*",
                .hasPrintsToShow => "bool",
                .unvotedPrints => "int",
            }, switch (field) {
                .dashboardConnectionManager => -1,
                .hasPrintsToShow => @intFromEnum(Signal.hasPrintsToShowChanged),
                .unvotedPrints => @intFromEnum(Signal.unvotedPrintsChanged),
            });
            property.setReadable(true);
            property.setWritable(field == .dashboardConnectionManager);
            property.setStdCppSet(field == .dashboardConnectionManager);
            property.setEnumOrFlag(field == .dashboardConnectionManager);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        self.qtModel().onRowCount(rowCount);
        self.qtModel().onData(data);
        self.qtModel().onRoleNames(roleNames);
        return self;
    }
    pub fn deinit(self: *Model) void {
        self.disconnect();
        for (self.rows.items) |*row| row.deinit();
        self.rows.deinit(allocator);
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    fn emit(self: *Model, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn disconnect(self: *Model) void {
        for (&self.subscriptions) |*connection| {
            if (connection.*) |value| {
                _ = qt.QObject.disconnect5(value);
                value.delete();
            }
            connection.* = null;
        }
    }
    fn setManager(self: *Model, next: ?qt.QObject) !void {
        if (next) |manager| if (!manager.inherits(dashboard_class)) return error.ExpectedDashboardManager;
        if ((if (self.manager) |value| value.ptr else null) == (if (next) |value| value.ptr else null)) return;
        // Replace subscriptions as well as the weak pointer, preventing replies
        // from a previous account/manager from changing the current model.
        self.disconnect();
        self.manager = next;
        if (next) |manager| {
            self.subscriptions[0] = qt.QObject.connect(manager, "2receivedPrintHistory(QJsonArray)", self.object, "1parsePrintHistoryFromJson(QJsonArray)");
            self.subscriptions[1] = qt.QObject.connect(manager, "2voteForPrintReply(QJsonObject)", self.object, "1parseVoteForPrintReply(QJsonObject)");
            self.subscriptions[2] = qt.QObject.connect(manager, "2destroyed(QObject*)", self.object, "1managerDestroyed()");
            const flags = try native_context.featureFlags();
            self.subscriptions[3] = qt.QObject.connect(flags, "2flagsChanged()", self.object, "1updateHistoryEnabled()");
            try self.updateEnabled();
        }
    }
    fn updateEnabled(self: *Model) !void {
        const manager = self.manager orelse return;
        const flags = try native_context.featureFlags();
        const name = qt.QVariant.new24("preform-flag-printvoting");
        defer name.delete();
        const enabled = try qml.invoke(flags, "qml_enabled(QString)", &.{name});
        defer enabled.delete();
        if (enabled.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidHistoryFeatureFlag;
        const library = try native_context.library();
        const set = library.pointer(*const fn (qt.QObject, bool) callconv(.c) void, registry.lifecycle.history_set_enabled);
        set(manager, enabled.toBool());
    }
    fn changed(self: *Model, row: usize) void {
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        const index = self.qtModel().index(@intCast(row), 0, parent);
        defer index.delete();
        var roles = [_]i32{257};
        self.qtModel().dataChanged3(index, index, &roles);
    }
    fn refreshCount(self: *Model) void {
        var count: i32 = 0;
        for (self.rows.items) |*row| if (row.state() == .NoVote) {
            count += 1;
        };
        if (self.unvoted == count) return;
        self.unvoted = count;
        self.emit(.unvotedPrintsChanged);
    }
    fn parseHistory(self: *Model, array: qt.QJsonArray) !void {
        const was_empty = self.rows.items.len == 0;
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        const count: usize = @intCast(array.size());
        for (0..count) |index| {
            const entry = array.at(@intCast(index));
            defer entry.delete();
            const object = entry.toObject();
            defer object.delete();
            const guid = values.string(object, "guid");
            defer guid.delete();
            if (index < self.rows.items.len and values.equal(guid, self.rows.items[index].get(.guid))) {
                const row = &self.rows.items[index];
                const status = values.status(object);
                if (row.state() != status) {
                    row.set(.printStatus, qt.QVariant.new4(@intFromEnum(status)));
                    if (status == .ThumbsUp) row.set(.feedbackUrl, qt.QVariant.new());
                    try row.rebuild();
                    self.changed(index);
                }
                const thumbnail = values.thumbnail(object);
                defer thumbnail.delete();
                if (!values.equal(thumbnail, row.get(.thumbnailUrl))) {
                    row.set(.thumbnailUrl, qt.QVariant.new3(thumbnail));
                    try row.rebuild();
                    self.changed(index);
                }
            } else {
                var row = try values.Row.parse(object);
                errdefer row.deinit();
                // Reserve before announcing an insertion; allocation failure
                // cannot leave Qt with an unmatched begin/end pair.
                try self.rows.ensureUnusedCapacity(allocator, 1);
                self.qtModel().beginInsertRows(parent, @intCast(index), @intCast(index));
                self.rows.insertAssumeCapacity(index, row);
                self.qtModel().endInsertRows();
            }
        }
        if (self.rows.items.len > count) {
            self.qtModel().beginRemoveRows(parent, @intCast(count), @intCast(self.rows.items.len - 1));
            for (self.rows.items[count..]) |*row| row.deinit();
            self.rows.shrinkRetainingCapacity(count);
            self.qtModel().endRemoveRows();
        }
        if (was_empty != (self.rows.items.len == 0)) self.emit(.hasPrintsToShowChanged);
        self.refreshCount();
    }
    fn vote(self: *Model, index: i32, status: values.Status) !void {
        // Ignore stale delegates safely instead of indexing a removed row.
        if (index < 0 or index >= self.rows.items.len) return;
        const row = &self.rows.items[@intCast(index)];
        const manager = self.manager orelse return;
        if (row.state() == .NoVote) {
            self.unvoted -= 1;
            self.emit(.unvotedPrintsChanged);
        }
        const label = qt.QVariant.new24(if (status == .ThumbsUp) "SUCCESS" else "FAILURE");
        defer label.delete();
        if (preform_history_send_vote((try native_context.library()).base, manager, row.get(.guid).constData().?, row.get(.printerSerial).constData().?, label.constData().?) != 1) return error.HistoryVoteFailed;
        row.set(.printStatus, qt.QVariant.new4(@intFromEnum(status)));
        try row.rebuild();
        self.changed(@intCast(index));
    }
    fn parseReply(self: *Model, object: qt.QJsonObject) !void {
        const guid = values.string(object, "print_run");
        defer guid.delete();
        for (self.rows.items, 0..) |*row, index| {
            if (!values.equal(guid, row.get(.guid))) continue;
            const value = object.value("feedback_url");
            defer value.delete();
            if (value.isNull() or value.isUndefined()) {
                row.set(.feedbackUrl, qt.QVariant.new());
            } else {
                const text = value.toString(allocator);
                defer allocator.free(text);
                row.set(.feedbackUrl, values.url(text));
            }
            try row.rebuild();
            self.changed(index);
            return;
        }
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (@as(Field, @enumFromInt(index))) {
            .dashboardConnectionManager => qml.arg(?*anyopaque, args, 0).* = if (self.manager) |manager| @ptrCast(manager.ptr) else null,
            .hasPrintsToShow => qml.arg(bool, args, 0).* = self.rows.items.len != 0,
            .unvotedPrints => qml.arg(i32, args, 0).* = self.unvoted,
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const pointer = qml.arg(?*anyopaque, args, 0).*;
            try self.setManager(if (pointer) |address| .{ .ptr = @ptrCast(address) } else null);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                self.emit(signal);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .parsePrintHistoryFromJson => try self.parseHistory(.{ .ptr = @ptrCast(args[1].?) }),
                .parseVoteForPrintReply => try self.parseReply(.{ .ptr = @ptrCast(args[1].?) }),
                .voteThumbsUp => try self.vote(qml.arg(i32, args, 1).*, .ThumbsUp),
                .voteThumbsDown => try self.vote(qml.arg(i32, args, 1).*, .ThumbsDown),
                .managerDestroyed => {
                    self.disconnect();
                    self.manager = null;
                },
                .updateHistoryEnabled => try self.updateEnabled(),
            }
        }
    }
    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        return if (parent.isValid()) 0 else @intCast(state(model).rows.items.len);
    }
    fn data(model: qt.QAbstractListModel, index: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const self = state(model);
        const row = index.row();
        if (!index.isValid() or row < 0 or row >= self.rows.items.len or index.column() != 0 or @intFromPtr(index.model().ptr) != @intFromPtr(model.ptr)) return qt.QVariant.new();
        return switch (role) {
            257 => qt.QVariant.new3(self.rows.items[@intCast(row)].gadget),
            258 => qt.QVariant.new3(self.rows.items[@intCast(row)].get(.section)),
            259 => qt.QVariant.new4(row),
            else => qt.QVariant.new(),
        };
    }
    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = [_]i32{ 257, 258, 259 };
            var values = [_]qt.C.libqt_string{
                .{ .len = "printDataModel".len, .data = "printDataModel" },
                .{ .len = "sectionModel".len, .data = "sectionModel" },
                .{ .len = "index".len, .data = "index" },
            };
        };
        return .{ .len = 3, .keys = &Names.keys, .values = &Names.values };
    }
};
fn state(model: qt.QAbstractListModel) *Model {
    return Object.from(.{ .ptr = @ptrCast(model.ptr) });
}
