//! Authoritative SDK materials, grouped like the desktop cost editor.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const profiles = @import("../print_settings/resolver.zig");
const native = @import("server_registry");

pub const Technology = enum { sla, sls };
pub const Material = struct {
    code: []const u8,
    technology: Technology,
    default_refresh_pct: f64,
};

extern fn preform_visit_materials(usize, *const anyopaque, *const fn (*anyopaque, qt.QObject, f64) callconv(.c) bool, *anyopaque) callconv(.c) c_int;

pub const Catalog = struct {
    arena: std.heap.ArenaAllocator,
    materials: []Material,

    pub fn load(allocator: std.mem.Allocator) !Catalog {
        const library = try native_context.library();
        try profiles.loadMaterials();
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        var collector: Collector = .{ .allocator = arena.allocator() };
        const registry = try native_context.materialRegistry();
        const status = preform_visit_materials(library.base, @ptrCast(registry.ptr), Collector.visit, &collector);
        if (collector.failure) |failure| return failure;
        if (status != 1) return error.NativeMaterialCatalogFailed;
        // The desktop's ordered map uses material code ordering; the QML view
        // separately sorts its translated display names.
        std.mem.sort(Material, collector.materials.items, {}, lessThan);
        return .{ .arena = arena, .materials = collector.materials.items };
    }

    pub fn deinit(self: *Catalog) void {
        self.arena.deinit();
    }

    pub fn get(self: Catalog, code: []const u8) ?Material {
        for (self.materials) |material| {
            if (std.mem.eql(u8, material.code, code)) return material;
        }
        return null;
    }
};

fn lessThan(_: void, a: Material, b: Material) bool {
    return std.mem.lessThan(u8, a.code, b.code);
}

const Collector = struct {
    allocator: std.mem.Allocator,
    materials: std.ArrayList(Material) = .empty,
    failure: ?anyerror = null,

    fn visit(context: *anyopaque, provider: qt.QObject, refresh: f64) callconv(.c) bool {
        const self: *Collector = @ptrCast(@alignCast(context));
        self.add(provider, refresh) catch |failure| {
            self.failure = failure;
            return false;
        };
        return true;
    }

    fn add(self: *Collector, provider: qt.QObject, refresh: f64) !void {
        if (!std.math.isFinite(refresh) or refresh < 0 or refresh > 100)
            return error.InvalidNativeMaterialRefreshRate;
        const scene = provider.property("material_Scene");
        defer scene.delete();
        const code_value = try qml.pointerGadgetProperty(scene, "identifier_materialCode");
        defer code_value.delete();
        const code = code_value.toString(self.allocator);
        if (code.len == 0) return error.NativeMaterialCodeMissing;
        const machine = try qml.pointerGadgetProperty(scene, "identifier_machineTypeId");
        defer machine.delete();
        const metadata = try qml.invoke(try native_context.pluginManager(), "qml_getMachineTypeMetadataWithMachineTypeId(QString)", &.{machine});
        defer metadata.delete();
        const sla = try qml.gadgetProperty(metadata, "isSLAOrUnknown");
        defer sla.delete();
        const sls = try qml.gadgetProperty(metadata, "isSLSOrUnknown");
        defer sls.delete();
        // Unknown or unsupported technologies do not enter either desktop tab.
        if (sla.toBool() == sls.toBool()) return;
        const technology: Technology = if (sla.toBool()) .sla else .sls;
        for (self.materials.items) |*material| {
            if (!std.mem.eql(u8, material.code, code)) continue;
            if (material.technology != technology) return error.ConflictingNativeMaterialTechnology;
            material.default_refresh_pct = @max(material.default_refresh_pct, refresh);
            return;
        }
        try self.materials.append(self.allocator, .{ .code = code, .technology = technology, .default_refresh_pct = refresh });
    }
};
