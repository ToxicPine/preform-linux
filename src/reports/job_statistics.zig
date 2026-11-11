//! Original job-report list model; Qt overrides and presentation stay in Zig.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const report = @import("job_report.zig");
const registry = @import("../materials/cost_registry.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Call = qt.qobjectdefs_enums.Call;

pub fn register() !void {
    try Object.register("PartCostEstimation", "JobStatisticsListModel");
    try Object.alias("LibPreForm.Native", "JobStatisticsListModel");
}

const Model = struct {
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    scene: ?qt.QObject = null,
    source: ?qt.QObject = null,
    enabled: bool = false,
    print_time: []const u8 = &.{},
    current: ?report.Report = null,
    subscriptions: [3]?qt.QMetaObject__Connection = @splat(null),

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "jobStatisticsChanged()", "isEnabledChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "qml_setPrintTime(QString)", "reload()", "sceneDestroyed()", "registryDestroyed()" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        inline for (.{ "scene", "registry", "isEnabled" }, 0..) |name, index| {
            const property = builder.addProperty32(name, if (index == 2) "bool" else "QObject*", if (index == 2) 1 else 0);
            property.setReadable(true);
            property.setWritable(true);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        const model = self.qtModel();
        model.onRowCount(rowCount);
        model.onData(data);
        model.onRoleNames(roleNames);
        return self;
    }

    pub fn deinit(self: *Model) void {
        self.disconnect();
        if (self.current) |*value| value.deinit();
        allocator.free(self.print_time);
        allocator.destroy(self);
    }

    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }

    fn disconnect(self: *Model) void {
        for (&self.subscriptions) |*subscription| {
            if (subscription.*) |connection| {
                _ = qt.QObject.disconnect5(connection);
                connection.delete();
                subscription.* = null;
            }
        }
    }

    fn connect(self: *Model) void {
        if (self.scene) |scene| self.subscriptions[0] = qt.QObject.connect(scene, "2destroyed(QObject*)", self.object, "1sceneDestroyed()");
        if (self.source) |source| {
            self.subscriptions[1] = qt.QObject.connect(source, "2materialCostRegistryChanged()", self.object, "1reload()");
            self.subscriptions[2] = qt.QObject.connect(source, "2destroyed(QObject*)", self.object, "1registryDestroyed()");
        }
    }

    fn rows(self: *Model) []const report.Row {
        return if (self.current) |value| value.rows else &.{};
    }

    fn emit(self: *Model, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, index, &args);
    }

    fn reload(self: *Model) !void {
        // Disabled reports retain their last completed data. Clearing a source
        // also clears its rows, so deleted projects never leave stale results.
        if (!self.enabled and self.scene != null and self.source != null) return;
        const next = if (self.enabled and self.scene != null and self.source != null)
            try report.Report.build(allocator, self.scene.?, try registry.from(self.source.?), self.print_time)
        else
            null;
        self.qtModel().beginResetModel();
        if (self.current) |*value| value.deinit();
        self.current = next;
        self.qtModel().endResetModel();
    }

    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (index) {
                0 => qml.arg(?*anyopaque, args, 0).* = if (self.scene) |value| @ptrCast(value.ptr) else null,
                1 => qml.arg(?*anyopaque, args, 0).* = if (self.source) |value| @ptrCast(value.ptr) else null,
                2 => qml.arg(bool, args, 0).* = self.enabled,
                else => {},
            }
        } else if (call == Call.WriteProperty) {
            if (index == 2) {
                const enabled = qml.arg(bool, args, 0).*;
                if (self.enabled == enabled) return;
                self.enabled = enabled;
                try self.reload();
                self.emit(1);
            } else if (index == 0 or index == 1) {
                const pointer = qml.arg(?*anyopaque, args, 0).*;
                const value = if (pointer) |p| qt.QObject{ .ptr = @ptrCast(p) } else null;
                if (value) |object| {
                    if (index == 0) {
                        if (!object.inherits("PreForm::Core::QmlScene")) return error.ExpectedNativeScene;
                    } else _ = try registry.from(object);
                }
                const destination = if (index == 0) &self.scene else &self.source;
                if ((if (destination.*) |v| v.ptr else null) == (if (value) |v| v.ptr else null)) return;
                self.disconnect();
                destination.* = value;
                self.connect();
                try self.reload();
                self.emit(0);
            }
        } else if (call == Call.InvokeMetaMethod) {
            switch (index) {
                2 => {
                    const value = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
                    defer value.delete();
                    const text = value.toString(allocator);
                    if (std.mem.eql(u8, text, self.print_time)) {
                        allocator.free(text);
                        return;
                    }
                    allocator.free(self.print_time);
                    self.print_time = text;
                    try self.reload();
                },
                3 => try self.reload(),
                4, 5 => {
                    self.disconnect();
                    if (index == 4) self.scene = null else self.source = null;
                    self.connect();
                    try self.reload();
                    self.emit(0);
                },
                else => {},
            }
        }
    }

    fn state(model: qt.QAbstractListModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }

    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        return if (parent.isValid()) 0 else @intCast(state(model).rows().len);
    }

    fn data(model: qt.QAbstractListModel, model_index: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const self = state(model);
        const index = model_index.row();
        if (!model_index.isValid() or index < 0 or model_index.column() != 0 or
            @intFromPtr(model_index.model().ptr) != @intFromPtr(model.ptr) or index >= self.rows().len)
            return qt.QVariant.new();
        const value = self.rows()[@intCast(index)];
        return switch (role) {
            257 => qt.QVariant.new24(value.label),
            258 => qt.QVariant.new24(value.value),
            259 => if (value.info) |text| qt.QVariant.new24(text) else qt.QVariant.new(),
            260 => qt.QVariant.new8(value.link),
            else => qt.QVariant.new(),
        };
    }

    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = [_]i32{ 257, 258, 259, 260 };
            var values = [_]qt.C.libqt_string{
                .{ .len = "label".len, .data = "label" },
                .{ .len = "value".len, .data = "value" },
                .{ .len = "infoIconText".len, .data = "infoIconText" },
                .{ .len = "linkToInputsPage".len, .data = "linkToInputsPage" },
            };
        };
        return .{ .len = 4, .keys = &Names.keys, .values = &Names.values };
    }
};
