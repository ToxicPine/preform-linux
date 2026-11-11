//! Hierarchical project rows with stable bindable data and native volume inputs.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const display = @import("data.zig");
const rows = @import("rows.zig");
const actions = @import("actions.zig");
const selection = @import("selection.zig");
const snapshots = @import("snapshot.zig");
const edit_camera = @import("../mesh_edit/edit.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Field = enum(i32) { projectInfoProvider, meshEditModeController, cameraManager, commandRunner, moveCount, isMovingGroup };
const Signal = enum(i32) { meshEditModeControllerChanged, cameraManagerChanged, moveCountChanged };
const Method = enum(i32) {
    handleBuildVolumeModified = std.enums.values(Signal).len,
    handleBuildVolumeDataChanged,
    handleBuildVolumesAdded,
    handleBuildVolumesRemoved,
    handleActiveBuildVolumeChanged,
    handleFeatureFlagsChanged,
    getBuildVolumeIndexFor,
    renameSceneItem,
    select,
    selectUntil,
    selectToggle,
    getSelectedCount,
    toggleVisibility,
    openEdit,
    beginItemMove,
    endItemMove,
    providerDestroyed,
    controllerDestroyed,
    cameraDestroyed,
    runnerDestroyed,
};
const class_names = [_][:0]const u8{
    "PreForm::ProjectInfoProvider",
    "PreForm::MeshEditMode::UI::MeshEditModeController",
    "PreForm::Camera::CameraManager",
    "PreForm::ProjectCommandRunner",
};

pub fn register() !void {
    try Object.register("LibPreForm.Native", "ProjectItemModel");
    try Object.alias("UI", "ProjectItemModel");
}

const Node = struct {
    id: rows.Id,
    kind: display.Kind,
    volume: i32,
    parent: ?*Node,
    children: std.ArrayList(*Node) = .empty,
    object: qt.QObject,
    fields: qt.QVariant,
    selection: ?*selection.State = null,
};

const Model = struct {
    pub const qt_class_name = "PreForm::UI::ProjectItemModel";
    pub const qt_base: qml.QtBaseKind = .item_model;
    object: qt.QObject,
    pointers: [4]?qt.QObject = @splat(null),
    subscriptions: [10]?qt.QMetaObject__Connection = @splat(null),
    roots: std.ArrayList(*Node) = .empty,
    live: std.AutoHashMapUnmanaged(*Node, void) = .empty,
    show_edits: bool = false,
    move_source: ?qt.QPersistentModelIndex = null,
    move_ids: selection.Set = .{},
    moving_group: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ switch (method) {
                .handleBuildVolumeModified, .handleBuildVolumeDataChanged => "(int)",
                .handleBuildVolumesAdded, .handleBuildVolumesRemoved => "(int,int)",
                .getBuildVolumeIndexFor => "(QModelIndex)",
                .renameSceneItem => "(QModelIndex,QString)",
                .select, .selectUntil, .selectToggle, .toggleVisibility, .openEdit, .beginItemMove, .endItemMove => "(QModelIndex)",
                else => "()",
            };
            const lookup = method == .getBuildVolumeIndexFor or method == .getSelectedCount;
            const interaction = method == .renameSceneItem or method == .select or method == .selectUntil or method == .selectToggle or method == .toggleVisibility or method == .openEdit or method == .beginItemMove or method == .endItemMove;
            const descriptor = if (lookup or interaction) builder.addMethod2(signature, if (lookup) "int" else "void") else builder.addSlot(signature);
            if (lookup or method == .toggleVisibility) descriptor.setConst();
            if (@intFromEnum(method) >= @intFromEnum(Method.providerDestroyed)) descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            switch (method) {
                .handleBuildVolumeModified, .handleBuildVolumeDataChanged => descriptor.setParameterNames(allocator, &.{"buildVolumeIndex"}),
                .handleBuildVolumesAdded, .handleBuildVolumesRemoved => descriptor.setParameterNames(allocator, &.{ "startIndex", "numberOfBuildVolumesRemoved" }),
                .getBuildVolumeIndexFor, .select, .selectUntil, .selectToggle, .toggleVisibility, .openEdit => descriptor.setParameterNames(allocator, &.{"index"}),
                .renameSceneItem => descriptor.setParameterNames(allocator, &.{ "index", "newName" }),
                .beginItemMove => descriptor.setParameterNames(allocator, &.{"source"}),
                .endItemMove => descriptor.setParameterNames(allocator, &.{"destination"}),
                else => {},
            }
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const pointer = @intFromEnum(field) < class_names.len;
            const property = builder.addProperty32(@tagName(field), if (pointer) class_names[@intFromEnum(field)] ++ "*" else if (field == .moveCount) "int" else "bool", switch (field) {
                .meshEditModeController => 0,
                .cameraManager => 1,
                .moveCount, .isMovingGroup => 2,
                else => -1,
            });
            property.setReadable(true);
            property.setWritable(pointer);
            property.setStdCppSet(pointer);
            property.setEnumOrFlag(pointer);
            if (field == .projectInfoProvider or field == .commandRunner) qml.required(property);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
        inline for (.{ .{ "ProjectItemType", .{ "BuildVolume", "Part", "MeshEdit" }, 0 }, .{ "ProjectItemModelRoles", .{ "ItemType", "DisplayData" }, 257 } }) |spec| {
            const enumeration = builder.addEnumerator(spec[0]);
            inline for (spec[1], 0..) |name, ordinal| _ = enumeration.addKey(name, spec[2] + ordinal);
            enumeration.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        const model = self.qtModel();
        model.onIndex(index);
        model.onParent(parent);
        model.onRowCount(rowCount);
        model.onColumnCount(columnCount);
        model.onData(data);
        model.onFlags(flags);
        model.onRoleNames(roleNames);
        model.onRemoveRows(removeRows);
        return self;
    }
    pub fn ready(self: *Model) !void {
        try self.connect();
        try self.updateFeatureFlag();
    }
    pub fn deinit(self: *Model) void {
        self.disconnect();
        if (self.move_source) |value| value.delete();
        self.move_ids.deinit(allocator);
        while (self.roots.pop()) |node| self.destroyNode(node);
        self.roots.deinit(allocator);
        self.live.deinit(allocator);
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QAbstractItemModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    fn emit(self: *Model, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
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
    fn connect(self: *Model) !void {
        if (self.pointers[0]) |provider| {
            inline for (.{
                .{ "2buildVolumeModified(int)", "1handleBuildVolumeModified(int)" },
                .{ "2buildVolumeDataChanged(int)", "1handleBuildVolumeDataChanged(int)" },
                .{ "2buildVolumesAdded(int,int)", "1handleBuildVolumesAdded(int,int)" },
                .{ "2buildVolumesRemoved(int,int)", "1handleBuildVolumesRemoved(int,int)" },
                .{ "2activeBuildVolumeIndexChanged()", "1handleActiveBuildVolumeChanged()" },
            }, 0..) |entry, slot| self.subscriptions[slot] = qt.QObject.connect(provider, entry[0], self.object, entry[1]);
        }
        inline for (.{ "1providerDestroyed()", "1controllerDestroyed()", "1cameraDestroyed()", "1runnerDestroyed()" }, 0..) |slot, i| {
            if (self.pointers[i]) |object| self.subscriptions[5 + i] = qt.QObject.connect(object, "2destroyed(QObject*)", self.object, slot);
        }
        self.subscriptions[9] = qt.QObject.connect(try native_context.featureFlags(), "2flagsChanged()", self.object, "1handleFeatureFlagsChanged()");
    }
    fn setPointer(self: *Model, field: Field, next: ?qt.QObject) !void {
        const slot: usize = @intCast(@intFromEnum(field));
        if (next) |object| if (!object.inherits(class_names[slot])) return error.UnexpectedProjectModelService;
        if ((if (self.pointers[slot]) |object| object.ptr else null) == (if (next) |object| object.ptr else null)) return;
        if (field == .projectInfoProvider) self.reset();
        self.disconnect();
        self.pointers[slot] = next;
        try self.connect();
        switch (field) {
            .projectInfoProvider => {
                if (next) |provider| {
                    const count = provider.property("buildVolumeCount");
                    defer count.delete();
                    try self.addVolumes(0, count.toInt());
                }
            },
            .meshEditModeController => self.emit(.meshEditModeControllerChanged),
            .cameraManager => self.emit(.cameraManagerChanged),
            else => {},
        }
    }
    fn updateFeatureFlag(self: *Model) !void {
        const name = qt.QVariant.new24("preform-flag-meshEditsInModelTree");
        defer name.delete();
        const enabled = try qml.invoke(try native_context.featureFlags(), "qml_enabled(QString)", &.{name});
        defer enabled.delete();
        if (enabled.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidProjectTreeFeatureFlag;
        if (self.show_edits == enabled.toBool()) return;
        self.show_edits = enabled.toBool();
        try self.refreshAll();
    }
    fn createNode(self: *Model, source: *const rows.Row, owner: ?*Node, volume: i32) !*Node {
        const node = try allocator.create(Node);
        errdefer allocator.destroy(node);
        const object = try display.create(source.kind, self.object);
        errdefer object.delete();
        try display.assign(object, source.fields);
        node.* = .{ .id = source.id, .kind = source.kind, .volume = volume, .parent = owner, .object = object, .fields = qt.QVariant.new3(source.fields) };
        errdefer {
            for (node.children.items) |child| self.destroyNode(child);
            node.children.deinit(allocator);
            node.fields.delete();
            if (node.selection) |state_value| {
                state_value.deinit();
                allocator.destroy(state_value);
            }
        }
        if (source.kind == .volume) {
            const state_value = try allocator.create(selection.State);
            state_value.* = .{};
            node.selection = state_value;
        }
        try node.children.ensureTotalCapacity(allocator, source.children.items.len);
        for (source.children.items) |*child| node.children.appendAssumeCapacity(try self.createNode(child, node, volume));
        try self.live.put(allocator, node, {});
        return node;
    }
    fn destroyNode(self: *Model, node: *Node) void {
        _ = self.live.remove(node);
        while (node.children.pop()) |child| self.destroyNode(child);
        node.children.deinit(allocator);
        node.fields.delete();
        if (node.selection) |state_value| {
            state_value.deinit();
            allocator.destroy(state_value);
        }
        node.object.delete();
        allocator.destroy(node);
    }
    fn reset(self: *Model) void {
        // The original resets only when replacing its provider. Ordinary
        // volume and row changes retain indexes through begin/end operations.
        if (self.clearMove()) self.emit(.moveCountChanged);
        self.qtModel().beginResetModel();
        while (self.roots.pop()) |node| self.destroyNode(node);
        self.qtModel().endResetModel();
    }
    fn addVolumes(self: *Model, start: i32, count: i32) !void {
        if (count == 0) return;
        const provider = self.pointers[0] orelse return;
        if (start < 0 or count < 0 or start > self.roots.items.len) return error.InvalidProjectVolumeInsertion;
        var pending: std.ArrayList(*Node) = .empty;
        defer pending.deinit(allocator);
        errdefer for (pending.items) |node| self.destroyNode(node);
        try pending.ensureTotalCapacity(allocator, @intCast(count));
        for (0..@intCast(count)) |i| {
            var row = try rows.Row.volume(provider, start + @as(i32, @intCast(i)), self.show_edits);
            defer row.deinit();
            pending.appendAssumeCapacity(try self.createNode(&row, null, start + @as(i32, @intCast(i))));
        }
        try self.roots.ensureUnusedCapacity(allocator, @intCast(count));
        const root = qt.QModelIndex.new3();
        defer root.delete();
        self.qtModel().beginInsertRows(root, start, start + count - 1);
        for (pending.items, 0..) |node, i| self.roots.insertAssumeCapacity(@as(usize, @intCast(start)) + i, node);
        pending.clearRetainingCapacity();
        self.reindexVolumes();
        self.qtModel().endInsertRows();
        try self.refreshAll();
    }
    fn removeVolumes(self: *Model, start: i32, count: i32) !void {
        if (count == 0) return;
        if (start < 0 or count < 0 or @as(i64, start) + count > self.roots.items.len) return error.InvalidProjectVolumeRemoval;
        const root = qt.QModelIndex.new3();
        defer root.delete();
        self.qtModel().beginRemoveRows(root, start, start + count - 1);
        for (0..@intCast(count)) |_| self.destroyNode(self.roots.orderedRemove(@intCast(start)));
        self.reindexVolumes();
        self.qtModel().endRemoveRows();
        try self.refreshAll();
    }
    fn reindexVolumes(self: *Model) void {
        for (self.roots.items, 0..) |node, i| setVolume(node, @intCast(i));
    }
    fn setVolume(node: *Node, volume: i32) void {
        node.volume = volume;
        for (node.children.items) |child| setVolume(child, volume);
    }
    fn refreshAll(self: *Model) !void {
        const provider = self.pointers[0] orelse return;
        const count = provider.property("buildVolumeCount");
        defer count.delete();
        // A project replacement can notify the active index between its
        // removal and insertion signals. Those signals own structural changes.
        if (count.toInt() != self.roots.items.len) return;
        for (0..self.roots.items.len) |i| try self.refreshVolume(@intCast(i));
    }
    fn refreshVolume(self: *Model, volume: i32) !void {
        const provider = self.pointers[0] orelse return;
        if (volume < 0 or volume >= self.roots.items.len) return;
        var row = try rows.Row.volume(provider, volume, self.show_edits);
        defer row.deinit();
        try self.update(self.roots.items[@intCast(volume)], &row);
    }
    fn update(self: *Model, node: *Node, source: *const rows.Row) !void {
        const type_value = source.fields.metaType();
        defer type_value.delete();
        if (!type_value.equals(source.fields.constData(), node.fields.constData())) {
            try display.assign(node.object, source.fields);
            node.fields.delete();
            node.fields = qt.QVariant.new3(source.fields);
            const changed = self.nodeIndex(node);
            defer changed.delete();
            var roles = [_]i32{258};
            self.qtModel().dataChanged3(changed, changed, &roles);
        }
        const parent_index = self.nodeIndex(node);
        defer parent_index.delete();
        for (source.children.items, 0..) |*child, target| {
            var found: ?usize = null;
            for (node.children.items[target..], target..) |candidate, i| {
                if (candidate.kind == child.kind and std.mem.eql(u8, &candidate.id, &child.id)) {
                    found = i;
                    break;
                }
            }
            if (found) |position| {
                if (position != target) {
                    if (!self.qtModel().beginMoveRows(parent_index, @intCast(position), @intCast(position), parent_index, @intCast(target))) return error.ProjectTreeMoveRejected;
                    const moved = node.children.orderedRemove(position);
                    node.children.insertAssumeCapacity(target, moved);
                    self.qtModel().endMoveRows();
                }
                try self.update(node.children.items[target], child);
            } else {
                const added = try self.createNode(child, node, node.volume);
                errdefer self.destroyNode(added);
                try node.children.ensureUnusedCapacity(allocator, 1);
                self.qtModel().beginInsertRows(parent_index, @intCast(target), @intCast(target));
                node.children.insertAssumeCapacity(target, added);
                self.qtModel().endInsertRows();
            }
        }
        if (node.children.items.len > source.children.items.len) {
            self.qtModel().beginRemoveRows(parent_index, @intCast(source.children.items.len), @intCast(node.children.items.len - 1));
            while (node.children.items.len > source.children.items.len) self.destroyNode(node.children.pop().?);
            self.qtModel().endRemoveRows();
        }
    }
    // Upstream indexes store the parent node, including null for volume rows.
    // Never dereference foreign/stale index pointers before checking membership.
    fn resolve(self: *Model, value: qt.QModelIndex) ?*Node {
        if (!value.isValid() or value.column() != 0 or value.row() < 0 or value.model().ptr != self.qtModel().ptr) return null;
        const siblings = if (value.internalPointer()) |pointer| blk: {
            const owner: *Node = @ptrCast(@alignCast(pointer));
            if (!self.live.contains(owner)) return null;
            break :blk owner.children.items;
        } else self.roots.items;
        const row: usize = @intCast(value.row());
        return if (row < siblings.len) siblings[row] else null;
    }
    fn nodeIndex(self: *Model, node: *Node) qt.QModelIndex {
        const siblings = if (node.parent) |owner| owner.children.items else self.roots.items;
        for (siblings, 0..) |candidate, row| if (candidate == node) return self.qtModel().createIndex3(@intCast(row), 0, node.parent);
        return qt.QModelIndex.new3();
    }
    fn activeVolume(provider: qt.QObject) i32 {
        const value = provider.property("activeBuildVolumeIndex");
        defer value.delete();
        return value.toInt();
    }
    fn selectItem(self: *Model, value: qt.QModelIndex, method: Method) !void {
        const provider = self.pointers[0] orelse return;
        const runner = self.pointers[3] orelse return;
        const node = self.resolve(value) orelse return;
        if (node.kind != .item) return;
        const volume = activeVolume(provider);
        if (method == .selectUntil and node.volume != volume) return;
        var root = node;
        while (root.parent) |owner| root = owner;
        const state_value = root.selection orelse return error.MissingProjectVolumeSelection;
        var current = try actions.ids(provider, .selected);
        defer current.deinit(allocator);
        var next = switch (method) {
            .select => try state_value.select(node.id),
            .selectToggle => try state_value.toggle(node.id, &current),
            .selectUntil => (try state_value.until(root, node, &current)) orelse return,
            else => unreachable,
        };
        defer next.deinit(allocator);
        // The original delegate switches an inactive volume before selecting
        // its row. The command always targets the provider's active volume.
        try actions.select(runner, provider, volume, &next);
    }
    fn renameItem(self: *Model, value: qt.QModelIndex, name: qt.QVariant) !void {
        const provider = self.pointers[0] orelse return;
        const runner = self.pointers[3] orelse return;
        const node = self.resolve(value) orelse return;
        // Root and edit names are handled separately by the original QML.
        if (node.kind != .item) return;
        try actions.rename(runner, provider, node.id, name);
    }
    fn toggleVisibility(self: *Model, value: qt.QModelIndex) !void {
        const provider = self.pointers[0] orelse return;
        const runner = self.pointers[3] orelse return;
        const node = self.resolve(value) orelse return;
        if (node.kind != .item) return;
        const visible = (try actions.visible(provider, node.id)) orelse return;
        var selected = try actions.ids(provider, .selected);
        defer selected.deinit(allocator);
        var hidden = try actions.ids(provider, .hidden);
        defer hidden.deinit(allocator);
        for (selected.keys()) |id| {
            if (visible) try hidden.put(allocator, id, {}) else _ = hidden.swapRemove(id);
        }
        try actions.hide(runner, provider, &hidden);
    }
    fn clearMove(self: *Model) bool {
        const changed = self.move_ids.count() != 0 or self.moving_group;
        if (self.move_source) |value| value.delete();
        self.move_source = null;
        self.move_ids.clearRetainingCapacity();
        self.moving_group = false;
        return changed;
    }
    fn openEdit(self: *Model, value: qt.QModelIndex) !void {
        const controller = self.pointers[1] orelse return;
        const provider = self.pointers[0] orelse return;
        const node = self.resolve(value) orelse return;
        if (node.kind != .edit) return;
        const kind = node.object.property("kind");
        defer kind.delete();
        // Hollow and texture have separate dialogs in the original panel.
        if (kind.toInt() != 0 and kind.toInt() != 1) return;
        const owner = node.parent orelse return;
        const scene_value = provider.property("scene");
        defer scene_value.delete();
        const storage = scene_value.constData() orelse return error.MissingProjectScene;
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(storage))).* orelse return error.MissingProjectScene;
        const scene = qt.QObject{ .ptr = @ptrCast(pointer) };
        const focus_camera = self.pointers[2] != null;
        const library = try native_context.library();
        var frame: edit_camera.Frame = undefined;
        const status = edit_camera.preform_project_open_edit(library.base, controller, scene, &owner.id, &node.id, kind.toInt(), if (focus_camera) &frame else null);
        if (status < 0) return error.NativeProjectEditOpenFailed;
        // Selection observers may replace/destroy the camera synchronously.
        if (status == 1 and focus_camera) if (self.pointers[2]) |camera| try edit_camera.focus(library.base, camera, &frame);
    }
    fn itemType(node: *Node) i32 {
        const value = node.object.property("type");
        defer value.delete();
        return value.toInt();
    }
    fn appendMoveItems(result: *selection.Set, node: *Node) anyerror!void {
        if (node.kind != .item) return;
        try result.put(allocator, node.id, {});
        for (node.children.items) |child| try appendMoveItems(result, child);
    }
    fn beginMove(self: *Model, value: qt.QModelIndex) !void {
        const provider = self.pointers[0] orelse return;
        _ = self.pointers[3] orelse return;
        var notify = self.clearMove();
        defer if (notify) self.emit(.moveCountChanged);
        const node = self.resolve(value) orelse return;
        if (node.kind != .item) return;
        const selected = node.object.property("selected");
        defer selected.delete();
        var ids: selection.Set = .{};
        defer ids.deinit(allocator);
        if (selected.toBool() and node.volume == activeVolume(provider)) {
            ids = try actions.ids(provider, .selected);
        } else try appendMoveItems(&ids, node);
        self.move_ids.deinit(allocator);
        self.move_ids = ids;
        ids = .{};
        // Retain identity if a rename reorders rows while a drag is active.
        // A reset/removal invalidates this safely instead of reusing its row.
        self.move_source = qt.QPersistentModelIndex.new2(value);
        // The original includes cage/powder-cake geometry in this property.
        self.moving_group = itemType(node) != 0;
        notify = true;
    }
    fn dropGroup(node: *Node) ?*Node {
        if (node.kind == .item and itemType(node) == 1) return node;
        const owner = node.parent orelse return null;
        return if (owner.kind == .item and itemType(owner) == 1) owner else null;
    }
    fn moveLeaves(result: *selection.Set, node: *Node, ids: ?*const selection.Set) anyerror!void {
        if (node.kind == .item and itemType(node) == 0 and (ids == null or ids.?.contains(node.id))) try result.put(allocator, node.id, {});
        for (node.children.items) |child| try moveLeaves(result, child, ids);
    }
    fn clearAnchor(root: *Node) void {
        const value = root.selection orelse return;
        value.anchor = null;
        value.previous.clearRetainingCapacity();
    }
    fn endMove(self: *Model, value: qt.QModelIndex) !void {
        const provider = self.pointers[0] orelse return;
        const runner = self.pointers[3] orelse return;
        const retained = self.move_source orelse return;
        const source_index = retained.toQModelIndex();
        defer source_index.delete();
        const source = self.resolve(source_index) orelse return;
        const destination = self.resolve(value) orelse return;
        if (self.move_ids.count() == 0) return;
        const from = source.volume;
        const to = destination.volume;
        const group = dropGroup(destination);
        const group_id: ?rows.Id = if (group) |node| node.id else null;
        const is_group = itemType(source) != 0;
        if (from == to) {
            if (is_group) return;
            if (group) |node| if (source.parent == node) return;
            if (source.parent.?.kind == .volume and group == null) return;
            var leaves: selection.Set = .{};
            defer leaves.deinit(allocator);
            try moveLeaves(&leaves, self.roots.items[@intCast(from)], &self.move_ids);
            const snapshot = try snapshots.Snapshot.read(provider, from);
            defer snapshot.deinit();
            clearAnchor(self.roots.items[@intCast(from)]);
            try actions.reparent(runner, provider, snapshot.scene, from, &leaves, group_id, false);
            return;
        }
        var ids = try self.move_ids.clone(allocator);
        defer ids.deinit(allocator);
        var existing: selection.Set = .{};
        defer existing.deinit(allocator);
        if (!is_group and group_id != null) try moveLeaves(&existing, self.roots.items[@intCast(to)], null);
        // The original consumes its list before submitting the native move.
        // Notify its count change too, so bound drag state cannot remain stale.
        self.move_ids.clearRetainingCapacity();
        self.emit(.moveCountChanged);
        try actions.move(runner, provider, &ids, from, to);
        clearAnchor(self.roots.items[@intCast(from)]);
        clearAnchor(self.roots.items[@intCast(to)]);
        // Whole groups always land at volume root. Parts dropped on a group
        // are regrouped with a second undoable command, as in the Mac app.
        if (!is_group and group_id != null) {
            var leaves: selection.Set = .{};
            defer leaves.deinit(allocator);
            // MoveModelsCommand can assign new UUIDs. Searching its old input
            // IDs (as upstream does) loses the destination-group operation.
            // Compare actual destination leaves across the synchronous move.
            try moveLeaves(&leaves, self.roots.items[@intCast(to)], null);
            for (existing.keys()) |id| _ = leaves.swapRemove(id);
            if (leaves.count() != 0) {
                const snapshot = try snapshots.Snapshot.read(provider, to);
                defer snapshot.deinit();
                try actions.reparent(runner, provider, snapshot.scene, to, &leaves, group_id, true);
            }
        }
    }
    pub fn dispatch(self: *Model, call: i32, local: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(local))) {
                .moveCount => qml.arg(i32, args, 0).* = @intCast(self.move_ids.count()),
                .isMovingGroup => qml.arg(bool, args, 0).* = self.moving_group,
                else => qml.arg(?*anyopaque, args, 0).* = if (self.pointers[@intCast(local)]) |object| @ptrCast(object.ptr) else null,
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const pointer = qml.arg(?*anyopaque, args, 0).*;
            try self.setPointer(@enumFromInt(local), if (pointer) |value| .{ .ptr = @ptrCast(value) } else null);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, local)) |signal| return self.emit(signal);
            switch (@as(Method, @enumFromInt(local))) {
                .handleBuildVolumeModified, .handleBuildVolumeDataChanged => try self.refreshVolume(qml.arg(i32, args, 1).*),
                .handleBuildVolumesAdded => try self.addVolumes(qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*),
                .handleBuildVolumesRemoved => try self.removeVolumes(qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*),
                .handleActiveBuildVolumeChanged => try self.refreshAll(),
                .handleFeatureFlagsChanged => try self.updateFeatureFlag(),
                .getBuildVolumeIndexFor => if (qml.result(i32, args)) |output| {
                    const node = self.resolve(.{ .ptr = @ptrCast(args[1].?) });
                    output.* = if (node) |value| value.volume else -1;
                },
                .getSelectedCount => if (qml.result(i32, args)) |output| {
                    output.* = 0;
                    if (self.pointers[0]) |provider| {
                        const scene_value = provider.property("scene");
                        defer scene_value.delete();
                        if (scene_value.constData()) |storage| if (@as(*const ?*anyopaque, @ptrCast(@alignCast(storage))).*) |pointer| {
                            const scene = qt.QObject{ .ptr = @ptrCast(pointer) };
                            const count = scene.property("selectedModelCount");
                            defer count.delete();
                            output.* = count.toInt();
                        };
                    }
                },
                .select, .selectUntil, .selectToggle => try self.selectItem(.{ .ptr = @ptrCast(args[1].?) }, @enumFromInt(local)),
                .renameSceneItem => {
                    const name = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
                    defer name.delete();
                    try self.renameItem(.{ .ptr = @ptrCast(args[1].?) }, name);
                },
                .toggleVisibility => try self.toggleVisibility(.{ .ptr = @ptrCast(args[1].?) }),
                .openEdit => try self.openEdit(.{ .ptr = @ptrCast(args[1].?) }),
                .beginItemMove => try self.beginMove(.{ .ptr = @ptrCast(args[1].?) }),
                .endItemMove => try self.endMove(.{ .ptr = @ptrCast(args[1].?) }),
                .providerDestroyed, .controllerDestroyed, .cameraDestroyed, .runnerDestroyed => {
                    const field: Field = @enumFromInt(local - @intFromEnum(Method.providerDestroyed));
                    try self.setPointer(field, null);
                },
            }
        }
    }
    fn state(model: qt.QAbstractItemModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }
    fn index(model: qt.QAbstractItemModel, row: i32, column: i32, owner: qt.QModelIndex) callconv(.c) qt.QModelIndex {
        if (row < 0 or column != 0) return qt.QModelIndex.new3();
        const self = state(model);
        const node = if (owner.isValid()) self.resolve(owner) orelse return qt.QModelIndex.new3() else null;
        const children = if (node) |value| value.children.items else self.roots.items;
        return if (row < children.len) model.createIndex3(row, column, node) else qt.QModelIndex.new3();
    }
    fn parent(model: qt.QAbstractItemModel, child: qt.QModelIndex) callconv(.c) qt.QModelIndex {
        const self = state(model);
        const node = self.resolve(child) orelse return qt.QModelIndex.new3();
        return if (node.parent) |owner| self.nodeIndex(owner) else qt.QModelIndex.new3();
    }
    fn rowCount(model: qt.QAbstractItemModel, owner: qt.QModelIndex) callconv(.c) i32 {
        const self = state(model);
        if (!owner.isValid()) return @intCast(self.roots.items.len);
        return @intCast((self.resolve(owner) orelse return 0).children.items.len);
    }
    fn columnCount(_: qt.QAbstractItemModel, _: qt.QModelIndex) callconv(.c) i32 {
        return 1;
    }
    fn removeRows(model: qt.QAbstractItemModel, row: i32, count: i32, owner: qt.QModelIndex) callconv(.c) bool {
        const self = state(model);
        const node = self.resolve(owner) orelse return false;
        if (row < 0 or count <= 0 or row >= node.children.items.len) return false;
        const first: usize = @intCast(row);
        const removed = @min(@as(usize, @intCast(count)), node.children.items.len - first);
        // This upstream primitive removes cached children only. Native project
        // changes have their own commands; a later refresh restores these rows.
        model.beginRemoveRows(owner, row, @intCast(first + removed - 1));
        for (0..removed) |_| self.destroyNode(node.children.orderedRemove(first));
        model.endRemoveRows();
        return true;
    }
    fn data(model: qt.QAbstractItemModel, value: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const node = state(model).resolve(value) orelse return qt.QVariant.new();
        return switch (role) {
            257 => qt.QVariant.new4(if (node.kind == .volume) 0 else if (node.kind == .edit) 2 else 1),
            258 => blk: {
                const pointer: ?*anyopaque = @ptrCast(node.object.ptr);
                break :blk qml.variant(qt.qmetatype_enums.Type.QObjectStar, @ptrCast(&pointer));
            },
            else => qt.QVariant.new(),
        };
    }
    fn flags(model: qt.QAbstractItemModel, value: qt.QModelIndex) callconv(.c) i32 {
        const node = state(model).resolve(value) orelse return 0;
        return if (node.kind == .edit) 0x21 else 0x2d;
    }
    fn roleNames(_: qt.QAbstractItemModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = [_]i32{ 257, 258 };
            var values = [_]qt.C.libqt_string{
                .{ .len = "itemType".len, .data = "itemType" },
                .{ .len = "displayData".len, .data = "displayData" },
            };
        };
        return .{ .len = 2, .keys = &Names.keys, .values = &Names.values };
    }
};
