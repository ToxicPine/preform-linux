//! Recovered desktop price storage and SLA cost arithmetic.
const std = @import("std");

pub const settings_group = "MaterialCostRegistry";
pub const settings_key = "persistentMaterialCostData";

pub const Entry = struct {
    versionedMaterialCode: []const u8,
    // Upstream also stores SLA's price per liter in this field. Do not convert
    // those values to price per kilogram based on the JSON field's name.
    cost_per_mass: ?f64 = null,
    material_refresh_rate_default_pct: f64,
};
const Document = struct { materialCostDataEntries: []Entry };

pub fn encode(allocator: std.mem.Allocator, entries: []const Entry) ![]u8 {
    return std.json.Stringify.valueAlloc(allocator, .{ .materialCostDataEntries = entries }, .{ .emit_null_optional_fields = false });
}

pub const Prices = struct {
    document: std.json.Parsed(Document),

    pub fn parse(allocator: std.mem.Allocator, text: []const u8) !Prices {
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
        errdefer parsed.deinit();
        // Typed JSON parsing also accepts numeric strings and optional nulls;
        // the upstream schema requires actual numbers when fields are present.
        if (parsed.value != .object) return error.InvalidMaterialPrices;
        const values = parsed.value.object.get("materialCostDataEntries") orelse return error.InvalidMaterialPrices;
        if (values != .array) return error.InvalidMaterialPrices;
        for (values.array.items) |value| {
            if (value != .object) return error.InvalidMaterialPrices;
            const code = value.object.get("versionedMaterialCode") orelse return error.InvalidMaterialPrices;
            const refresh = value.object.get("material_refresh_rate_default_pct") orelse return error.InvalidMaterialPrices;
            if (code != .string or !number(refresh)) return error.InvalidMaterialPrices;
            if (value.object.get("cost_per_mass")) |price| {
                if (!number(price)) return error.InvalidMaterialPrices;
            }
        }
        const document = try std.json.parseFromValueLeaky(Document, parsed.arena.allocator(), parsed.value, .{ .ignore_unknown_fields = true });
        const entries = document.materialCostDataEntries;
        for (entries, 0..) |entry, index| {
            const refresh = entry.material_refresh_rate_default_pct;
            if (!std.math.isFinite(refresh) or refresh < 0 or refresh > 100) return error.InvalidMaterialRefreshRate;
            if (entry.cost_per_mass) |cost| {
                if (!std.math.isFinite(cost) or cost < 0) return error.InvalidMaterialPrice;
            }
            // A duplicate cannot reliably identify the price the user intended.
            // Reject the document rather than silently charging either amount.
            for (entries[0..index]) |previous| {
                if (std.mem.eql(u8, previous.versionedMaterialCode, entry.versionedMaterialCode)) return error.DuplicateMaterialPrice;
            }
        }
        return .{ .document = .{ .arena = parsed.arena, .value = document } };
    }
    pub fn deinit(self: Prices) void {
        self.document.deinit();
    }
    pub fn get(self: Prices, code: []const u8) ?Entry {
        for (self.document.value.materialCostDataEntries) |entry| {
            if (std.mem.eql(u8, entry.versionedMaterialCode, code)) return entry;
        }
        return null;
    }
};

fn number(value: std.json.Value) bool {
    return value == .integer or value == .float;
}

pub const SlaVolumes = struct {
    // These are the native print-scale-corrected volumes, including generated
    // geometry only where indicated. Hidden models are excluded by the caller.
    models_mm3: f64,
    models_and_supports_mm3: f64,
    selected_models_and_supports_mm3: f64,
};
pub const SlaCost = struct {
    part: f64,
    supports: f64,
    total: f64,
    selected: f64,
};

pub const SlsMasses = struct { part_kg: f64, total_powder_kg: f64 };
pub const SlsCost = struct { part: f64, excess: f64, total: f64 };

/// Match the desktop refresh/packing arithmetic and its empty-print guard.
/// Total powder includes the SDK's fixed preprint/postprint consumption.
pub fn slsExcess(masses: SlsMasses, refresh_pct: f64) !f64 {
    if (!std.math.isFinite(refresh_pct) or refresh_pct < 0 or refresh_pct > 100)
        return error.InvalidMaterialRefreshRate;
    if (!std.math.isFinite(masses.part_kg) or !std.math.isFinite(masses.total_powder_kg) or
        masses.part_kg < 0 or masses.total_powder_kg < masses.part_kg)
        return error.InvalidMaterialMass;
    if (masses.part_kg < std.math.floatMin(f64) or masses.total_powder_kg < std.math.floatMin(f64)) return 0;
    const packing_pct = masses.part_kg / masses.total_powder_kg * 100;
    return @max(0, (refresh_pct - packing_pct) / 100 * masses.total_powder_kg);
}

pub fn sls(masses: SlsMasses, refresh_pct: f64, price_per_kg: ?f64) !?SlsCost {
    const price = price_per_kg orelse return null;
    if (!std.math.isFinite(price) or price < 0) return error.InvalidMaterialPrice;
    const excess_kg = try slsExcess(masses, refresh_pct);
    const part = masses.part_kg * price;
    const excess = excess_kg * price;
    const total = part + excess;
    if (!std.math.isFinite(part) or !std.math.isFinite(excess) or !std.math.isFinite(total))
        return error.MaterialCostOverflow;
    return .{ .part = part, .excess = excess, .total = total };
}

/// Missing prices remain missing; an explicitly saved zero is a valid price.
/// Match the desktop's two divisions before multiplication and total addition.
pub fn sla(volumes: SlaVolumes, price_per_liter: ?f64) !?SlaCost {
    const price = price_per_liter orelse return null;
    if (!std.math.isFinite(price) or price < 0) return error.InvalidMaterialPrice;
    inline for (std.meta.fields(SlaVolumes)) |field| {
        const volume = @field(volumes, field.name);
        if (!std.math.isFinite(volume) or volume < 0) return error.InvalidMaterialVolume;
    }
    if (volumes.models_and_supports_mm3 < volumes.models_mm3 or
        volumes.selected_models_and_supports_mm3 > volumes.models_and_supports_mm3) return error.InvalidMaterialVolume;
    const part = volumes.models_mm3 / 1000 / 1000 * price;
    const supports = (volumes.models_and_supports_mm3 - volumes.models_mm3) / 1000 / 1000 * price;
    const result: SlaCost = .{
        .part = part,
        .supports = supports,
        .total = part + supports,
        .selected = volumes.selected_models_and_supports_mm3 / 1000 / 1000 * price,
    };
    inline for (std.meta.fields(SlaCost)) |field| {
        if (!std.math.isFinite(@field(result, field.name))) return error.MaterialCostOverflow;
    }
    return result;
}
