//! Native scene hierarchy and sintered part masses for the original print report.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const prices = @import("../materials/cost_registry.zig");
const usage = @import("../materials/usage.zig");

pub const Id = [16]u8;
extern fn preform_visit_model_report(usize, *const anyopaque, *const fn (*anyopaque, *const Id, i32, i32, i32, [*]const u8, usize, f64, bool) callconv(.c) bool, *anyopaque) callconv(.c) c_int;

pub const Row = struct {
    id: Id,
    depth: i32,
    children: i32,
    name: []const u8,
    powder: []const u8,
    cost: ?[]const u8,
    geometry: bool = false,
};
const Item = struct {
    id: Id,
    depth: i32,
    children: i32,
    group: bool,
    geometry: bool,
    name: []const u8,
    mass: f64,
};
pub const Report = struct {
    arena: std.heap.ArenaAllocator,
    rows: []Row,

    pub fn deinit(self: *Report) void {
        self.arena.deinit();
    }

    pub fn build(allocator: std.mem.Allocator, scene: qt.QObject, source: *prices.Registry) !?Report {
        const statistics = (try usage.statistics(scene)) orelse return null;
        const library = try native_context.library();
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        var collector: Collector = .{ .allocator = a, .density = statistics.powderDensityFused_gpcm3 };
        const status = preform_visit_model_report(library.base, native.coreScene(@ptrCast(scene.ptr)), Collector.visit, &collector);
        if (collector.failure) |failure| return failure;
        if (status != 1) return error.NativeModelReportFailed;
        // Read the actual scene material code, independently of the UI's active
        // profile: report snapshots may belong to another build volume.
        const knobs_value = scene.property("material_SceneKnobs");
        defer knobs_value.delete();
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(knobs_value.constData().?))).* orelse return error.NativeMaterialKnobsUnavailable;
        const knobs = qt.QObject{ .ptr = @ptrCast(pointer) };
        const code_value = knobs.property("identifier_materialCode");
        defer code_value.delete();
        const entry = source.getEntry(code_value.toString(a));
        const price = if (entry) |value| value.cost_per_mass else null;
        var rows: std.ArrayList(Row) = .empty;
        var index: usize = 0;
        while (index < collector.items.items.len) _ = try append(a, collector.items.items, &index, &rows, price);
        return .{ .arena = arena, .rows = rows.items };
    }
};

// Return each subtree's mass once. Summing every flattened descendant row
// double-counts nested groups; the report must conserve its leaf/geometry mass.
fn append(a: std.mem.Allocator, items: []const Item, index: *usize, rows: *std.ArrayList(Row), price: ?f64) !f64 {
    const item = items[index.*];
    index.* += 1;
    const position = rows.items.len;
    try rows.append(a, undefined);
    if (item.group and item.geometry) {
        var geometry = try row(a, .{
            .id = item.id,
            .depth = item.depth + 1,
            .children = 0,
            .group = false,
            .geometry = false,
            .name = "Group Geometry",
            .mass = item.mass,
        }, item.mass, price);
        geometry.geometry = true;
        try rows.append(a, geometry);
    }
    var mass = item.mass;
    while (index.* < items.len and items[index.*].depth > item.depth)
        mass += try append(a, items, index, rows, price);
    rows.items[position] = try row(a, item, mass, price);
    return mass;
}
fn row(a: std.mem.Allocator, item: Item, mass: f64, price: ?f64) !Row {
    const amount = if (price) |value| mass * value else null;
    if (!std.math.isFinite(mass) or (amount != null and !std.math.isFinite(amount.?))) return error.InvalidModelReportCost;
    return .{ .id = item.id, .depth = item.depth, .children = item.children, .name = item.name, .powder = qt.QString.number32(a, mass, 'f', 3), .cost = if (amount) |value| qt.QString.number32(a, value, 'f', 2) else null };
}
const Collector = struct {
    allocator: std.mem.Allocator,
    density: f64,
    items: std.ArrayList(Item) = .empty,
    failure: ?anyerror = null,
    fn visit(context: *anyopaque, id: *const Id, depth: i32, kind: i32, children: i32, name: [*]const u8, length: usize, volume: f64, geometry: bool) callconv(.c) bool {
        const self: *Collector = @ptrCast(@alignCast(context));
        self.add(id.*, depth, kind, children, name[0..length], volume, geometry) catch |failure| {
            self.failure = failure;
            return false;
        };
        return true;
    }
    fn add(self: *Collector, id: Id, depth: i32, kind: i32, children: i32, name: []const u8, volume: f64, geometry: bool) !void {
        if (!std.math.isFinite(volume) or volume < 0 or depth < 0 or children < 0) return error.InvalidNativeModelReportItem;
        const mass = volume / 1000 * self.density / 1000;
        try self.items.append(self.allocator, .{ .id = id, .depth = depth, .children = children, .group = kind == 1, .geometry = geometry, .name = try self.allocator.dupe(u8, name), .mass = mass });
    }
};
