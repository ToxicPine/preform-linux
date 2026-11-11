//! Original hierarchical part report, backed by native geometry and metadata.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const report = @import("model_report.zig");
const registry = @import("../materials/cost_registry.zig");
const tree = @import("../qt/shallow_tree_model.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Call = qt.qobjectdefs_enums.Call;
const Field = enum(i32) { scene, registry, isEnabled };
const Signal = enum(i32) { modelStatisticsChanged, isEnabledChanged, backgroundProcessingCompleted };
const Method = enum(i32) { reload = std.enums.values(Signal).len, sceneDestroyed, registryDestroyed };

pub fn register() !void {
    try tree.register();
    try Object.register("PartCostEstimation", "ModelStatisticsListModel");
    try Object.alias("LibPreForm.Native", "ModelStatisticsListModel");
}

const Model = struct {
    pub const Base = tree.Object;
    pub const qt_class_name = "PreForm::PartCostEstimation::ModelStatisticsListModel";
    base: tree.Model,
    scene: ?qt.QObject = null,
    source: ?qt.QObject = null,
    enabled: bool = false,
    current: ?report.Report = null,
    subscriptions: [3]?qt.QMetaObject__Connection = @splat(null),

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal_name| {
            const signal = builder.addSignal(@tagName(signal_name) ++ "()");
            signal.delete();
        }
        inline for (std.enums.values(Method)) |method_name| {
            const method = builder.addSlot(@tagName(method_name) ++ "()");
            method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), switch (field) {
                .scene => "PreForm::Core::QmlScene*",
                .registry => "PreForm::PartCostEstimation::MaterialCostRegistry*",
                .isEnabled => "bool",
            }, @intFromEnum(if (field == .isEnabled) Signal.isEnabledChanged else Signal.modelStatisticsChanged));
            property.setReadable(true);
            property.setWritable(true);
            property.setStdCppSet(true);
            property.setEnumOrFlag(field != .isEnabled);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .base = tree.Model.initialize(object, refresh) };
        const model = self.qtModel();
        model.onRowCount(rowCount);
        model.onData(data);
        model.onRoleNames(roleNames);
        return self;
    }

    pub fn deinit(self: *Model) void {
        self.disconnect();
        if (self.current) |*value| value.deinit();
        self.base.deinit();
        allocator.destroy(self);
    }

    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.base.object.ptr) };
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
        if (self.scene) |scene| self.subscriptions[0] = qt.QObject.connect(scene, "2destroyed(QObject*)", self.base.object, "1sceneDestroyed()");
        if (self.source) |source| {
            self.subscriptions[1] = qt.QObject.connect(source, "2materialCostRegistryChanged()", self.base.object, "1reload()");
            self.subscriptions[2] = qt.QObject.connect(source, "2destroyed(QObject*)", self.base.object, "1registryDestroyed()");
        }
    }

    fn rows(self: *Model) []const report.Row {
        return if (self.current) |value| value.rows else &.{};
    }

    fn emit(self: *Model, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }

    fn refresh(object: qt.QObject) !void {
        try Object.from(object).reload();
    }

    fn reload(self: *Model) !void {
        // Disabled reports retain their last completed data. Clearing a source
        // also clears its rows, so deleted projects never leave stale results.
        if (!self.enabled and self.scene != null and self.source != null) return;
        const next = if (self.enabled and self.scene != null and self.source != null)
            try report.Report.build(allocator, self.scene.?, try registry.from(self.source.?))
        else
            null;
        self.qtModel().beginResetModel();
        if (self.current) |*value| value.deinit();
        self.current = next;
        self.qtModel().endResetModel();
        self.emit(.backgroundProcessingCompleted);
    }

    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) switch (@as(Field, @enumFromInt(index))) {
            .scene => qml.arg(?*anyopaque, args, 0).* = if (self.scene) |value| @ptrCast(value.ptr) else null,
            .registry => qml.arg(?*anyopaque, args, 0).* = if (self.source) |value| @ptrCast(value.ptr) else null,
            .isEnabled => qml.arg(bool, args, 0).* = self.enabled,
        } else if (call == Call.WriteProperty) {
            const field: Field = @enumFromInt(index);
            if (field == .isEnabled) {
                const enabled = qml.arg(bool, args, 0).*;
                if (self.enabled == enabled) return;
                self.enabled = enabled;
                try self.reload();
                self.emit(.isEnabledChanged);
            } else {
                const pointer = qml.arg(?*anyopaque, args, 0).*;
                const value = if (pointer) |p| qt.QObject{ .ptr = @ptrCast(p) } else null;
                if (value) |object| {
                    if (field == .scene) {
                        if (!object.inherits("PreForm::Core::QmlScene")) return error.ExpectedNativeScene;
                    } else _ = try registry.from(object);
                }
                const destination = if (field == .scene) &self.scene else &self.source;
                if ((if (destination.*) |v| v.ptr else null) == (if (value) |v| v.ptr else null)) return;
                self.disconnect();
                destination.* = value;
                self.connect();
                try self.reload();
                self.emit(.modelStatisticsChanged);
            }
        } else if (call == Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                self.emit(signal);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .reload => try self.reload(),
                .sceneDestroyed, .registryDestroyed => |method| {
                    self.disconnect();
                    if (method == .sceneDestroyed) self.scene = null else self.source = null;
                    self.connect();
                    try self.reload();
                    self.emit(.modelStatisticsChanged);
                },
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
            258 => qml.variant(qt.qmetatype_enums.Type.QUuid, @ptrCast(@constCast(&value.id))),
            259 => qt.QVariant.new4(value.depth),
            260 => qt.QVariant.new8(value.children != 0),
            261 => qt.QVariant.new8(!value.geometry and self.base.isExpanded(value.id)),
            262 => qt.QVariant.new4(value.children),
            265 => qt.QVariant.new24(value.name),
            266 => qt.QVariant.new24(value.powder),
            // Missing prices remain invalid, so the original delegate can
            // present its Enter Info link. Explicit zero formats as 0.00.
            267 => if (value.cost) |text| qt.QVariant.new24(text) else qt.QVariant.new(),
            else => qt.QVariant.new(),
        };
    }

    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = [_]i32{ 258, 259, 260, 261, 262, 263, 265, 266, 267 };
            var values = [_]qt.C.libqt_string{
                .{ .len = "uuid".len, .data = "uuid" },
                .{ .len = "depth".len, .data = "depth" },
                .{ .len = "isRootNode".len, .data = "isRootNode" },
                .{ .len = "expanded".len, .data = "expanded" },
                .{ .len = "numChildren".len, .data = "numChildren" },
                .{ .len = "parentId".len, .data = "parentId" },
                .{ .len = "modelName".len, .data = "modelName" },
                .{ .len = "modelPowder".len, .data = "modelPowder" },
                .{ .len = "modelCost".len, .data = "modelCost" },
            };
        };
        return .{ .len = Names.keys.len, .keys = &Names.keys, .values = &Names.values };
    }
};
