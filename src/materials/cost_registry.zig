//! Saved material-price access for the recovered desktop cost calculator.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const cost = @import("cost.zig");
const catalog = @import("catalog.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Registry);

pub fn register() !void {
    try Object.register("LibPreForm.Native", "MaterialCostRegistry");
}

pub fn from(object: qt.QObject) !*Registry {
    if (!object.inherits(Registry.qt_class_name)) return error.ExpectedMaterialCostRegistry;
    return Object.from(object);
}

pub const Registry = struct {
    pub const qt_class_name = "PreForm::PartCostEstimation::MaterialCostRegistry";
    object: qt.QObject,
    settings: qt.QSettings,
    prices: ?cost.Prices = null,
    materials: ?catalog.Catalog = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const changed = builder.addSignal("materialCostRegistryChanged()");
        changed.delete();
        const method = builder.addMethod2("qml_slaCosts(QObject*)", "QVariantList");
        method.delete();
        const reload = builder.addMethod2("qml_reload()", "void");
        reload.delete();
        inline for (.{ "isSLAMaterial(QString)", "isSLSMaterial(QString)" }) |signature| {
            const classify = builder.addMethod2(signature, "bool");
            classify.delete();
        }
        const materials = builder.addMethod2("qml_materials()", "QVariantList");
        materials.delete();
        const statistics = builder.addMethod2("qml_slsStatistics(QObject*)", "QVariantMap");
        statistics.delete();
    }
    pub fn init(object: qt.QObject) !*Registry {
        const self = try allocator.create(Registry);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object) };
        errdefer self.deinit();
        self.materials = catalog.Catalog.load(allocator) catch |failure| switch (failure) {
            error.NativeServicesUnavailable => null,
            else => return failure,
        };
        self.settings.beginGroup(cost.settings_group);
        self.read();
        return self;
    }
    pub fn deinit(self: *Registry) void {
        if (self.prices) |prices| prices.deinit();
        if (self.materials) |*materials| materials.deinit();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn read(self: *Registry) void {
        if (self.prices) |prices| prices.deinit();
        self.prices = null;
        self.settings.sync();
        const fallback = qt.QVariant.new24("");
        defer fallback.delete();
        const value = self.settings.value(cost.settings_key, fallback);
        defer value.delete();
        const text = value.toString(allocator);
        defer allocator.free(text);
        if (text.len != 0) self.prices = cost.Prices.parse(allocator, text) catch null;
    }

    /// Editor snapshots own their strings and remain valid after registry
    /// updates/destruction. Only materials supported by the SDK enter the UI.
    pub fn snapshot(self: *Registry) !cost.Prices {
        var entries: std.ArrayList(cost.Entry) = .empty;
        defer entries.deinit(allocator);
        if (self.materials) |materials| for (materials.materials) |material| {
            try entries.append(allocator, self.getEntry(material.code).?);
        };
        const encoded = try cost.encode(allocator, entries.items);
        defer allocator.free(encoded);
        return cost.Prices.parse(allocator, encoded);
    }

    pub fn getEntry(self: *Registry, code: []const u8) ?cost.Entry {
        const materials = self.materials orelse return null;
        const material = materials.get(code) orelse return null;
        if (self.prices) |prices| if (prices.get(code)) |saved| return saved;
        return .{ .versionedMaterialCode = material.code, .material_refresh_rate_default_pct = material.default_refresh_pct };
    }

    pub fn save(self: *Registry, entries: []const cost.Entry) !void {
        const encoded = try cost.encode(allocator, entries);
        defer allocator.free(encoded);
        const prices = try cost.Prices.parse(allocator, encoded);
        errdefer prices.deinit();
        const value = qt.QVariant.new24(encoded);
        defer value.delete();
        self.settings.setValue(cost.settings_key, value);
        self.settings.sync();
        if (self.settings.status() != qt.qsettings_enums.Status.NoError) return error.MaterialPriceStorageFailed;
        if (self.prices) |previous| previous.deinit();
        self.prices = prices;
        var signal_args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &signal_args);
    }
    pub fn dispatch(self: *Registry, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        if (index == 1) {
            const result = try self.calculate(qml.arg(?*anyopaque, args, 1).*);
            defer result.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QVariantList, result);
        } else if (index == 2) {
            self.read();
            var signal_args = [_]?*anyopaque{null};
            Object.emit(self.object, 0, &signal_args);
        } else if (index == 3 or index == 4) {
            const value = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
            defer value.delete();
            const code = value.toString(allocator);
            defer allocator.free(code);
            const material = if (self.materials) |materials| materials.get(code) else null;
            if (qml.result(bool, args)) |destination| destination.* = if (material) |entry| entry.technology == (if (index == 3) catalog.Technology.sla else catalog.Technology.sls) else false;
        } else if (index == 5) {
            const values = try self.materialValues();
            defer values.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QVariantList, values);
        } else if (index == 6) {
            const pointer = qml.arg(?*anyopaque, args, 1).*;
            const statistics = if (pointer) |p| try @import("usage.zig").statistics(.{ .ptr = @ptrCast(p) }) else null;
            const map_type = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
            defer map_type.delete();
            const value = if (statistics) |result| try result.toVariant() else qt.QVariant.new2(map_type);
            defer value.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QVariantMap, value);
        }
    }

    fn materialValues(self: *Registry) !qt.QVariant {
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (values.items) |value| value.delete();
            values.deinit(allocator);
        }
        if (self.materials) |materials| for (materials.materials) |material| {
            const code = qt.QVariant.new24(material.code);
            defer code.delete();
            const technology = qt.QVariant.new24(@tagName(material.technology));
            defer technology.delete();
            const refresh = qt.QVariant.new9(material.default_refresh_pct);
            defer refresh.delete();
            var fields = [_]qt.QVariant{ code, technology, refresh };
            const row = qt.QVariant.new20(&fields);
            errdefer row.delete();
            try values.append(allocator, row);
        };
        return qt.QVariant.new20(values.items);
    }
    fn calculate(self: *Registry, pointer: ?*anyopaque) !qt.QVariant {
        var output = [_]qt.QVariant{
            qt.QVariant.new24(""), qt.QVariant.new24(""),
            qt.QVariant.new24(""), qt.QVariant.new24(""),
        };
        defer for (output) |value| value.delete();
        if (pointer) |p| calculate: {
            const scene = qt.QObject{ .ptr = @ptrCast(p) };
            if (!scene.inherits("PreForm::Core::QmlScene")) break :calculate;
            const prices = self.prices orelse break :calculate;
            // Use the SDK's technology classification, never printer/model-name
            // heuristics. SLS pricing still requires its separate powder path.
            const machine = scene.property("machineTypeIdString");
            defer machine.delete();
            const metadata = try qml.invoke(try native_context.pluginManager(), "qml_getMachineTypeMetadataWithMachineTypeId(QString)", &.{machine});
            defer metadata.delete();
            const sla = try qml.gadgetProperty(metadata, "isSLAOrUnknown");
            defer sla.delete();
            const sls = try qml.gadgetProperty(metadata, "isSLSOrUnknown");
            defer sls.delete();
            if (!sla.toBool() or sls.toBool()) break :calculate;
            const knobs_value = scene.property("material_SceneKnobs");
            defer knobs_value.delete();
            const knobs_pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(knobs_value.constData().?))).* orelse break :calculate;
            const knobs = qt.QObject{ .ptr = @ptrCast(knobs_pointer) };
            const code_value = knobs.property("identifier_materialCode");
            defer code_value.delete();
            const code = code_value.toString(allocator);
            defer allocator.free(code);
            const entry = prices.get(code) orelse break :calculate;
            if (entry.material_refresh_rate_default_pct >= std.math.floatMin(f64)) break :calculate;
            const value = (cost.sla(.{
                .models_mm3 = volume(scene, "visibleModelsVolume_withoutSupports_mm3"),
                .models_and_supports_mm3 = volume(scene, "visibleModelsVolume_withSupports_mm3"),
                .selected_models_and_supports_mm3 = volume(scene, "visibleSelectedModelsVolume_withSupports_mm3"),
            }, entry.cost_per_mass) catch null) orelse break :calculate;
            for ([_]f64{ value.part, value.selected, value.supports, value.total }, &output) |number, *destination| {
                const text = qt.QString.number32(allocator, number, 'f', 2);
                defer allocator.free(text);
                const formatted = qt.QVariant.new24(text);
                defer formatted.delete();
                destination.swap(formatted);
            }
        }
        return qt.QVariant.new20(&output);
    }
};

fn volume(scene: qt.QObject, name: [:0]const u8) f64 {
    const value = scene.property(name);
    defer value.delete();
    return value.toDouble();
}
