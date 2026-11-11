//! Side-panel rows over native scene hierarchy and live mesh-editing state.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const tree = @import("../qt/shallow_tree_model.zig");
const native_context = @import("../native/context.zig");
const abi = @import("../native/abi.zig");
const label_camera = @import("../mesh_edit/edit.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Field = enum(i32) { scene, meshEditModeController, cameraManager };
const Signal = enum(i32) { sceneChanged, meshEditModeControllerChanged, cameraManagerChanged };
const Method = enum(i32) {
    qml_getNameAtIndex = std.enums.values(Signal).len,
    qml_getModelIdAtIndex,
    qml_handleMeshLabelClick,
    reload,
    sceneDestroyed,
    controllerDestroyed,
    cameraDestroyed,
};
const Role = enum(i32) {
    uuid = 258,
    depth,
    isRootNode,
    expanded,
    numChildren,
    parentId,
    name = 265,
    editableName,
    modelId,
    meshLabels,
    selectedMeshLabelId,
    hasCage,
    hasFrame,
};
const class_names: std.EnumArray(Field, [:0]const u8) = .init(.{
    .scene = "PreForm::Core::QmlScene",
    .meshEditModeController = "PreForm::MeshEditMode::UI::MeshEditModeController",
    .cameraManager = "PreForm::Camera::CameraManager",
});
comptime {
    for (std.enums.values(Field), std.enums.values(Signal)) |field, signal| {
        std.debug.assert(@intFromEnum(field) == @intFromEnum(signal));
        std.debug.assert(std.mem.eql(u8, @tagName(signal), @tagName(field) ++ "Changed"));
    }
}
extern fn preform_models_list_snapshot(usize, *const anyopaque, qt.QObject, qt.QVariant) callconv(.c) c_int;
extern fn preform_models_scenes_equal(usize, *const anyopaque, *const anyopaque, *bool) callconv(.c) c_int;

pub fn register() !void {
    try tree.register();
    try Object.register("LibPreForm.Native", "ModelsListViewModel");
    try Object.alias("UI.Private", "ModelsListViewModel");
}
const Row = struct {
    values: std.EnumArray(Role, qt.QVariant),
    fn parse(input: qt.QVariant, base: *const tree.Model) !Row {
        var fields = input.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        // Validate all names before cloning any owned values.
        inline for (std.enums.values(Role)) |role| {
            if (role != .expanded and !fields.contains(@tagName(role))) return error.NativeModelListFieldUnavailable;
        }
        const uuid = fields.get("uuid").?.toUuid();
        defer uuid.delete();
        const id = @as(*const tree.Id, @ptrCast(@alignCast(uuid.ptr))).*;
        var self: Row = undefined;
        inline for (std.enums.values(Role)) |role| self.values.set(role, if (role == .expanded)
            qt.QVariant.new8(base.isExpanded(id))
        else
            qt.QVariant.new3(fields.get(@tagName(role)).?));
        return self;
    }
    fn deinit(self: *Row) void {
        for (self.values.values) |value| value.delete();
    }
    fn get(self: *const Row, role: Role) qt.QVariant {
        return self.values.get(role);
    }
    fn equal(self: *const Row, other: *const Row) bool {
        for (self.values.values, other.values.values) |a, b| {
            if (a.typeId() != b.typeId()) return false;
            const meta = a.metaType();
            defer meta.delete();
            if (!meta.equals(a.constData(), b.constData())) return false;
        }
        return true;
    }
};
const Model = struct {
    pub const Base = tree.Object;
    pub const qt_class_name = "PreForm::UI::ModelsListViewModel";
    base: tree.Model,
    pointers: std.EnumArray(Field, ?qt.QObject) = .initFill(null),
    subscriptions: [5]?qt.QMetaObject__Connection = @splat(null),
    rows: std.ArrayList(Row) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const lookup = method == .qml_getNameAtIndex or method == .qml_getModelIdAtIndex;
            const descriptor = if (lookup)
                builder.addMethod2(@tagName(method) ++ "(int)", "QString")
            else if (method == .qml_handleMeshLabelClick)
                builder.addMethod2("qml_handleMeshLabelClick(QString,QString)", "void")
            else
                builder.addSlot(@tagName(method) ++ "()");
            if (lookup) {
                descriptor.setConst();
                descriptor.setParameterNames(allocator, &.{"idx"});
            } else if (method == .qml_handleMeshLabelClick) {
                descriptor.setParameterNames(allocator, &.{ "modelId", "modifierId" });
            } else descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), (comptime class_names.get(field)) ++ "*", @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(true);
            property.setStdCppSet(true);
            property.setEnumOrFlag(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .base = tree.Model.initialize(object, refresh) };
        self.qtModel().onRowCount(rowCount);
        self.qtModel().onData(data);
        self.qtModel().onRoleNames(roleNames);
        return self;
    }
    pub fn deinit(self: *Model) void {
        self.disconnect();
        for (self.rows.items) |*row| row.deinit();
        self.rows.deinit(allocator);
        self.base.deinit();
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.base.object.ptr) };
    }
    fn emit(self: *Model, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }
    fn disconnect(self: *Model) void {
        for (&self.subscriptions) |*entry| {
            if (entry.*) |connection| {
                _ = qt.QObject.disconnect5(connection);
                connection.delete();
            }
            entry.* = null;
        }
    }
    fn connect(self: *Model) void {
        if (self.pointers.get(.scene)) |scene| self.subscriptions[0] = qt.QObject.connect(scene, "2destroyed(QObject*)", self.base.object, "1sceneDestroyed()");
        if (self.pointers.get(.meshEditModeController)) |controller| {
            self.subscriptions[1] = qt.QObject.connect(controller, "2stateChanged()", self.base.object, "1reload()");
            self.subscriptions[2] = qt.QObject.connect(controller, "2dataReady()", self.base.object, "1reload()");
            self.subscriptions[3] = qt.QObject.connect(controller, "2destroyed(QObject*)", self.base.object, "1controllerDestroyed()");
        }
        if (self.pointers.get(.cameraManager)) |camera| self.subscriptions[4] = qt.QObject.connect(camera, "2destroyed(QObject*)", self.base.object, "1cameraDestroyed()");
    }
    fn set(self: *Model, field: Field, next: ?qt.QObject) !void {
        if (next) |object| {
            if (!object.inherits(class_names.get(field))) return error.UnexpectedModelListService;
        }
        const previous = self.pointers.get(field);
        if ((if (previous) |object| object.ptr else null) == (if (next) |object| object.ptr else null)) return;
        if (field == .scene and previous != null and next != null) {
            const library = try native_context.library();
            var equal = false;
            if (preform_models_scenes_equal(library.base, abi.coreScene(@ptrCast(previous.?.ptr)), abi.coreScene(@ptrCast(next.?.ptr)), &equal) != 1)
                return error.NativeModelsListSceneComparisonFailed;
            if (equal) {
                // Equal contents need no row changes, but the weak link must
                // follow the new object when the old snapshot is destroyed.
                self.disconnect();
                self.pointers.set(.scene, next);
                self.connect();
                return;
            }
        }
        self.disconnect();
        self.pointers.set(field, next);
        self.connect();
        // The original controller setter notifies before rebuilding its rows.
        // Keep equal pointer assignments connected, and clear dead services.
        if (field != .scene) self.emit(@enumFromInt(@intFromEnum(field)));
        if (field != .cameraManager) try self.reload();
    }
    fn refresh(object: qt.QObject) !void {
        try Object.from(object).reload();
    }
    fn selectLabel(self: *Model, args: qml.Args) !void {
        const scene = self.pointers.get(.scene) orelse return;
        const controller = self.pointers.get(.meshEditModeController) orelse return;
        const library = try native_context.library();
        const focus_camera = self.pointers.get(.cameraManager) != null;
        var frame: label_camera.Frame = undefined;
        const status = label_camera.preform_models_select_label(library.base, controller, abi.coreScene(@ptrCast(scene.ptr)), args[1].?, args[2].?, if (focus_camera) &frame else null);
        if (status < 0) return error.NativeModelsListSelectionFailed;
        if (status == 1 and focus_camera) if (self.pointers.get(.cameraManager)) |value| try label_camera.focus(library.base, value, &frame);
    }
    fn reload(self: *Model) !void {
        var next: std.ArrayList(Row) = .empty;
        defer {
            for (next.items) |*row| row.deinit();
            next.deinit(allocator);
        }
        if (self.pointers.get(.scene)) |scene| if (self.pointers.get(.meshEditModeController)) |controller| {
            const snapshot = qt.QVariant.new();
            defer snapshot.delete();
            if (preform_models_list_snapshot((try native_context.library()).base, abi.coreScene(@ptrCast(scene.ptr)), controller, snapshot) != 1) return error.NativeModelsListSnapshotFailed;
            const entries = snapshot.toList(allocator);
            defer allocator.free(entries);
            defer for (entries) |entry| entry.delete();
            var hidden_depth: ?i32 = null;
            for (entries) |entry| {
                var row = try Row.parse(entry, &self.base);
                errdefer row.deinit();
                const depth = row.get(.depth).toInt();
                if (hidden_depth) |limit| {
                    if (depth > limit) {
                        row.deinit();
                        continue;
                    }
                    hidden_depth = null;
                }
                if (!row.get(.isRootNode).toBool() or !row.get(.expanded).toBool()) hidden_depth = depth;
                try next.append(allocator, row);
            }
        };
        try self.apply(&next);
    }
    fn apply(self: *Model, next: *std.ArrayList(Row)) !void {
        // The original compares positions, updates changed rows, then trims
        // or appends the tail; persistent indices and delegates stay intact.
        try self.rows.ensureTotalCapacity(allocator, next.items.len);
        var changed = false;
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        for (0..@min(self.rows.items.len, next.items.len)) |index| {
            if (self.rows.items[index].equal(&next.items[index])) continue;
            std.mem.swap(Row, &self.rows.items[index], &next.items[index]);
            const model_index = self.qtModel().index(@intCast(index), 0, parent);
            defer model_index.delete();
            var roles: [0]i32 = .{};
            self.qtModel().dataChanged3(model_index, model_index, &roles);
            changed = true;
        }
        if (self.rows.items.len > next.items.len) {
            self.qtModel().beginRemoveRows(parent, @intCast(next.items.len), @intCast(self.rows.items.len - 1));
            for (self.rows.items[next.items.len..]) |*row| row.deinit();
            self.rows.shrinkRetainingCapacity(next.items.len);
            self.qtModel().endRemoveRows();
            changed = true;
        } else if (self.rows.items.len < next.items.len) {
            const start = self.rows.items.len;
            self.qtModel().beginInsertRows(parent, @intCast(start), @intCast(next.items.len - 1));
            self.rows.appendSliceAssumeCapacity(next.items[start..]);
            next.shrinkRetainingCapacity(start);
            self.qtModel().endInsertRows();
            changed = true;
        }
        if (changed) self.emit(.sceneChanged);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            qml.arg(?*anyopaque, args, 0).* = if (self.pointers.get(@enumFromInt(index))) |object| @ptrCast(object.ptr) else null;
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const pointer = qml.arg(?*anyopaque, args, 0).*;
            try self.set(@enumFromInt(index), if (pointer) |value| .{ .ptr = @ptrCast(value) } else null);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| {
                self.emit(signal);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .qml_getNameAtIndex, .qml_getModelIdAtIndex => |method| {
                    const row = qml.arg(i32, args, 1).*;
                    const value = if (row < 0 or row >= self.rows.items.len)
                        qt.QVariant.new24("")
                    else
                        qt.QVariant.new3(self.rows.items[@intCast(row)].get(if (method == .qml_getNameAtIndex) .name else .modelId));
                    defer value.delete();
                    try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
                },
                .reload => try self.reload(),
                .qml_handleMeshLabelClick => try self.selectLabel(args),
                .sceneDestroyed, .controllerDestroyed, .cameraDestroyed => |method| {
                    const field: Field = switch (method) {
                        .sceneDestroyed => .scene,
                        .controllerDestroyed => .meshEditModeController,
                        .cameraDestroyed => .cameraManager,
                        else => unreachable,
                    };
                    try self.set(field, null);
                },
            }
        }
    }
    fn state(model: qt.QAbstractListModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }
    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        return if (parent.isValid()) 0 else @intCast(state(model).rows.items.len);
    }
    fn data(model: qt.QAbstractListModel, index: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const self = state(model);
        const row = index.row();
        if (!index.isValid() or row < 0 or row >= self.rows.items.len or index.column() != 0 or @intFromPtr(index.model().ptr) != @intFromPtr(model.ptr)) return qt.QVariant.new();
        const field = std.enums.fromInt(Role, role) orelse return qt.QVariant.new();
        return qt.QVariant.new3(self.rows.items[@intCast(row)].get(field));
    }
    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = ids: {
                var result: [std.enums.values(Role).len]i32 = undefined;
                for (std.enums.values(Role), 0..) |role, i| result[i] = @intFromEnum(role);
                break :ids result;
            };
            var values = names: {
                var result: [std.enums.values(Role).len]qt.C.libqt_string = undefined;
                for (std.enums.values(Role), 0..) |role, i| {
                    const name = @tagName(role);
                    result[i] = .{ .len = name.len, .data = name.ptr };
                }
                break :names result;
            };
        };
        return .{ .len = Names.keys.len, .keys = &Names.keys, .values = &Names.values };
    }
};
