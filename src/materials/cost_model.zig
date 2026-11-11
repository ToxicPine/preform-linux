//! Original price-editor contract backed by libqt6zig's list model overrides.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const cost = @import("cost.zig");
const registry = @import("cost_registry.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Call = qt.qobjectdefs_enums.Call;

pub fn register() !void {
    try Object.register("PartCostEstimation", "MaterialCostSettingsListModel");
    try Object.alias("LibPreForm.Native", "MaterialCostSettingsListModel");
}

const Model = struct {
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    source: ?qt.QObject = null,
    subscriptions: [2]?qt.QMetaObject__Connection = @splat(null),
    baseline: ?cost.Prices = null,
    staged: ?cost.Prices = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "registryChanged()", "isApplyButtonEnabledChanged()", "modelDataUpdated()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "qml_applyAllMaterialCostSettingUpdates()", "qml_resetRefreshRateField(QString)", "qml_resetCostField(QString)", "qml_clearAllUpdates()", "reload()", "sourceDestroyed()" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        const source = builder.addProperty32("registry", "QObject*", 0);
        source.setReadable(true);
        source.setWritable(true);
        source.delete();
        const dirty_property = builder.addProperty32("isApplyButtonEnabled", "bool", 1);
        dirty_property.setReadable(true);
        dirty_property.setWritable(false);
        dirty_property.delete();
    }

    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        const model = self.qtModel();
        model.onRowCount(rowCount);
        model.onData(data);
        model.onSetData(setData);
        model.onRoleNames(roleNames);
        return self;
    }

    pub fn deinit(self: *Model) void {
        self.disconnect();
        self.clear();
        allocator.destroy(self);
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

    fn clear(self: *Model) void {
        if (self.baseline) |prices| prices.deinit();
        if (self.staged) |prices| prices.deinit();
        self.baseline = null;
        self.staged = null;
    }

    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }

    fn rows(self: *Model) []cost.Entry {
        return if (self.staged) |prices| prices.document.value.materialCostDataEntries else &.{};
    }

    fn emit(self: *Model, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, index, &args);
    }

    fn reload(self: *Model) !void {
        // Prepare both snapshots before announcing/resetting the existing rows.
        const baseline = if (self.source) |source| try (try registry.from(source)).snapshot() else null;
        errdefer if (baseline) |prices| prices.deinit();
        const staged = if (self.source) |source| try (try registry.from(source)).snapshot() else null;
        self.qtModel().beginResetModel();
        self.clear();
        self.baseline = baseline;
        self.staged = staged;
        self.qtModel().endResetModel();
        self.emit(1);
        self.emit(2);
    }

    fn dirty(self: *Model) bool {
        const baseline = self.baseline orelse return false;
        for (self.rows(), baseline.document.value.materialCostDataEntries) |entry, saved| {
            if (!equal(entry.material_refresh_rate_default_pct, saved.material_refresh_rate_default_pct)) return true;
            if ((entry.cost_per_mass == null) != (saved.cost_per_mass == null)) return true;
            if (entry.cost_per_mass) |price| if (!equal(price, saved.cost_per_mass.?)) return true;
        }
        return false;
    }

    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            if (index == 0) qml.arg(?*anyopaque, args, 0).* = if (self.source) |source| @ptrCast(source.ptr) else null;
            if (index == 1) qml.arg(bool, args, 0).* = self.dirty();
        } else if (call == Call.WriteProperty and index == 0) {
            const pointer = qml.arg(?*anyopaque, args, 0).*;
            const source = if (pointer) |p| qt.QObject{ .ptr = @ptrCast(p) } else null;
            if (source) |value| _ = try registry.from(value);
            if ((if (self.source) |value| value.ptr else null) == (if (source) |value| value.ptr else null)) return;
            self.disconnect();
            self.source = source;
            if (source) |value| {
                self.subscriptions[0] = qt.QObject.connect(value, "2materialCostRegistryChanged()", self.object, "1reload()");
                self.subscriptions[1] = qt.QObject.connect(value, "2destroyed(QObject*)", self.object, "1sourceDestroyed()");
            }
            try self.reload();
            self.emit(0);
        } else if (call == Call.InvokeMetaMethod) {
            switch (index) {
                3 => if (self.source) |source| try (try registry.from(source)).save(self.rows()),
                4, 5 => {
                    const value = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
                    defer value.delete();
                    const code = value.toString(allocator);
                    defer allocator.free(code);
                    const baseline = self.baseline orelse return;
                    const saved = baseline.get(code) orelse return;
                    for (self.rows(), 0..) |*entry, row| {
                        if (!std.mem.eql(u8, entry.versionedMaterialCode, code)) continue;
                        if (index == 4) entry.material_refresh_rate_default_pct = saved.material_refresh_rate_default_pct else entry.cost_per_mass = saved.cost_per_mass;
                        self.changed(@intCast(row), if (index == 4) 259 else 258);
                        break;
                    }
                },
                6, 7 => try self.reload(),
                8 => {
                    self.disconnect();
                    self.source = null;
                    try self.reload();
                    self.emit(0);
                },
                else => {},
            }
        }
    }

    fn changed(self: *Model, row: i32, role: i32) void {
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        const model_index = self.qtModel().index(row, 0, parent);
        defer model_index.delete();
        var roles = [_]i32{role};
        self.qtModel().dataChanged3(model_index, model_index, &roles);
        self.emit(1);
        self.emit(2);
    }

    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        if (parent.isValid()) return 0;
        return @intCast(state(model).rows().len);
    }

    fn validRow(self: *Model, model_index: qt.QModelIndex) ?usize {
        const row = model_index.row();
        if (!model_index.isValid() or row < 0 or model_index.column() != 0 or
            @intFromPtr(model_index.model().ptr) != @intFromPtr(self.object.ptr) or
            row >= self.rows().len) return null;
        return @intCast(row);
    }

    fn data(model: qt.QAbstractListModel, model_index: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const self = state(model);
        const row = self.validRow(model_index) orelse return qt.QVariant.new();
        const entry = self.rows()[row];
        if (role == 257) return qt.QVariant.new24(entry.versionedMaterialCode);
        const value = switch (role) {
            258 => entry.cost_per_mass orelse return qt.QVariant.new(),
            259 => entry.material_refresh_rate_default_pct / 100 * 100,
            else => return qt.QVariant.new(),
        };
        const text = qt.QString.number32(allocator, value, 'f', 2);
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }

    fn setData(model: qt.QAbstractListModel, model_index: qt.QModelIndex, value: qt.QVariant, role: i32) callconv(.c) bool {
        const self = state(model);
        const row = self.validRow(model_index) orelse return false;
        if (role != 258 and role != 259) return false;
        var converted = false;
        const number = value.toDouble1(&converted);
        if (!converted or !std.math.isFinite(number) or number < 0 or (role == 259 and number > 100)) return false;
        const entry = &self.rows()[row];
        if (role == 258) {
            if (entry.cost_per_mass) |previous| if (equal(previous, number)) return false;
            entry.cost_per_mass = number;
        } else {
            if (equal(entry.material_refresh_rate_default_pct, number)) return false;
            entry.material_refresh_rate_default_pct = number;
        }
        self.changed(@intCast(row), role);
        return true;
    }

    fn state(model: qt.QAbstractListModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }

    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = [_]i32{ 257, 258, 259 };
            var values = [_]qt.C.libqt_string{
                .{ .len = "materialCostSettingName".len, .data = "materialCostSettingName" },
                .{ .len = "materialCostSettingCost".len, .data = "materialCostSettingCost" },
                .{ .len = "materialCostSettingRefreshRate".len, .data = "materialCostSettingRefreshRate" },
            };
        };
        // libqt6zig copies this map and its strings; it does not free them.
        return .{ .len = 3, .keys = &Names.keys, .values = &Names.values };
    }
};

fn equal(a: f64, b: f64) bool {
    const difference = @abs(a - b);
    return difference < std.math.floatMin(f64) or difference < @abs(a + b) * std.math.floatEps(f64);
}
