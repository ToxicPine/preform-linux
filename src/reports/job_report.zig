//! Recovered job-report rows using native scene geometry and material settings.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const profiles = @import("../print_settings/resolver.zig");
const native = @import("../native/abi.zig");
const prices = @import("../materials/cost_registry.zig");
const cost = @import("../materials/cost.zig");
const usage = @import("../materials/usage.zig");

const Inputs = extern struct { models: i64, cages: i64, layer_mm: f64, adaptive: bool };
extern fn preform_job_report_inputs(usize, *const anyopaque, *Inputs) callconv(.c) bool;

pub const Row = struct { label: []const u8, value: []const u8, info: ?[]const u8 = null, link: bool = false };
pub const Report = struct {
    arena: std.heap.ArenaAllocator,
    rows: []Row,

    pub fn deinit(self: *Report) void {
        self.arena.deinit();
    }

    pub fn build(allocator: std.mem.Allocator, scene: qt.QObject, source: *prices.Registry, print_time: []const u8) !?Report {
        const statistics = (try usage.statistics(scene)) orelse return null;
        const library = try native_context.library();
        var inputs: Inputs = undefined;
        if (!preform_job_report_inputs(library.base, native.coreScene(@ptrCast(scene.ptr)), &inputs))
            return error.NativeJobReportInputsFailed;
        if (inputs.models < 0 or inputs.cages < 0 or !std.math.isFinite(inputs.layer_mm) or inputs.layer_mm < 0)
            return error.InvalidNativeJobReportInputs;
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        const material_value = scene.property("material_SceneKnobs");
        defer material_value.delete();
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(material_value.constData().?))).* orelse return error.NativeMaterialKnobsUnavailable;
        const knobs = qt.QObject{ .ptr = @ptrCast(pointer) };
        const code_value = knobs.property("identifier_materialCode");
        defer code_value.delete();
        const code = code_value.toString(a);
        const entry = source.getEntry(code);
        const masses: cost.SlsMasses = .{
            .part_kg = statistics.massOfSinteredPowder_g / 1000,
            .total_powder_kg = statistics.massOfTotalPowderUse_g / 1000,
        };
        const refresh = if (entry) |value| value.material_refresh_rate_default_pct else 0;
        const price = if (entry) |value| value.cost_per_mass else null;
        const costs = try cost.sls(masses, refresh, price);
        const excess = try cost.slsExcess(masses, refresh);
        const material_name = try displayName(a, knobs);
        const layers = scene.property("numLayers");
        defer layers.delete();
        const height = scene.property("visibleModelsHeightFromBuildPlatform_mm");
        defer height.delete();
        const rows = try a.create([18]Row);
        rows.* = .{
            row(a, "Material", material_name),
            .{ .label = tr(a, "Refresh Rate"), .value = if (entry != null) number(a, refresh / 100 * 100, 2, "%") else "N/A", .link = entry == null },
            money(a, "Material Cost per kg", price),
            row(a, "Layer Height", if (inputs.adaptive) tr(a, "Adaptive") else number(a, inputs.layer_mm, 3, " mm")),
            row(a, "Estimated Total Print Time", if (print_time.len == 0) "N/A" else try a.dupe(u8, print_time)),
            row(a, "Model Count", try std.fmt.allocPrint(a, "{d}", .{inputs.models})),
            row(a, "Cage Count", try std.fmt.allocPrint(a, "{d}", .{inputs.cages})),
            row(a, "Total Layers Count", try std.fmt.allocPrint(a, "{d}", .{layers.toInt()})),
            row(a, "Total Print Height", number(a, height.toDouble() / 10, 3, " cm")),
            row(a, "Mass Packing Density", number(a, statistics.massPackingDensity * 100, 2, "%")),
            .{ .label = tr(a, "Volumetric Packing Density"), .value = number(a, statistics.volumetricPackingDensity * 100, 2, "%"), .info = tr(a, "Calculated as pre-shrinkage part volume / build volume. Higher packing density results in less waste.") },
            row(a, "Total Powder", number(a, masses.total_powder_kg, 3, " kg")),
            row(a, "Total Sintered Powder", number(a, masses.part_kg, 3, " kg")),
            row(a, "Total Unsintered Powder", number(a, statistics.massOfTotalUnsinteredPowder_g / 1000, 3, " kg")),
            .{ .label = tr(a, "Excess Powder"), .value = number(a, excess, 3, " kg"), .info = tr(a, "Calculated as (Refresh Rate - Mass Packing Density) * Total Powder. If this value is < 0, Excess Powder remains at 0.") },
            money(a, "Total Print Cost", if (costs) |value| value.total else null),
            money(a, "Part Cost", if (costs) |value| value.part else null),
            money(a, "Excess Powder Cost", if (costs) |value| value.excess else null),
        };
        return .{ .arena = arena, .rows = rows[0..] };
    }
};

fn tr(a: std.mem.Allocator, text: [:0]const u8) []const u8 {
    // The desktop's free row builders call QObject::staticMetaObject.tr().
    return qt.QCoreApplication.translate(a, "QObject", text);
}
fn number(a: std.mem.Allocator, value: f64, precision: i32, unit: []const u8) []const u8 {
    const text = qt.QString.number32(a, value, 'f', precision);
    return if (unit.len == 0) text else std.mem.concat(a, u8, &.{ text, unit }) catch @panic("OutOfMemory");
}
fn row(a: std.mem.Allocator, label: [:0]const u8, value: []const u8) Row {
    return .{ .label = tr(a, label), .value = value };
}
fn money(a: std.mem.Allocator, label: [:0]const u8, value: ?f64) Row {
    return .{ .label = tr(a, label), .value = if (value) |price| number(a, price, 2, "") else tr(a, "Enter Info"), .link = value == null };
}

fn displayName(a: std.mem.Allocator, knobs: qt.QObject) ![]const u8 {
    var request: std.array_hash_map.String(qt.QVariant) = .empty;
    defer {
        for (request.values()) |value| value.delete();
        request.deinit(a);
    }
    inline for (.{ .{ "machine_type_id", "identifier_machineTypeId" }, .{ "required_capabilities", "identifier_requiredCapabilities" }, .{ "versioned_material_code", "identifier_materialCode" }, .{ "layer_thickness_mm", "identifier_layerThickness_mm" } }) |pair| {
        const value = knobs.property(pair[1]);
        errdefer value.delete();
        try request.put(a, pair[0], value);
    }
    const map = qt.QVariant.new22(a, request);
    defer map.delete();
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const pointer = (try profiles.resolveProfile(map, null, diagnostic)) orelse return error.NativeReportMaterialNameUnavailable;
    const profile = qt.QObject{ .ptr = @ptrCast(pointer) };
    defer profile.delete();
    const value = profile.property("materialNameWithVersion");
    defer value.delete();
    return value.toString(a);
}
