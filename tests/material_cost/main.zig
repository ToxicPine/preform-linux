const std = @import("std");
const cost = @import("material_cost");
const expect = std.testing.expect;
const equal = std.testing.expectEqual;
const near = std.testing.expectApproxEqAbs;

test "SLS refresh consumption charges parts and only excess fresh powder" {
    const masses: cost.SlsMasses = .{ .part_kg = 2, .total_powder_kg = 10 };
    try near(@as(f64, 1), try cost.slsExcess(masses, 30), 1e-12);
    try equal(@as(f64, 0), try cost.slsExcess(masses, 10));
    try equal(@as(f64, 0), try cost.slsExcess(masses, 0));
    try near(@as(f64, 8), try cost.slsExcess(masses, 100), 1e-12);
    const value = (try cost.sls(masses, 30, 80)).?;
    try near(@as(f64, 160), value.part, 1e-12);
    try near(@as(f64, 80), value.excess, 1e-12);
    try near(@as(f64, 240), value.total, 1e-12);
    try expect(try cost.sls(masses, 30, null) == null);
    try equal(@as(f64, 0), (try cost.sls(masses, 30, 0)).?.total);
    try equal(@as(f64, 0), try cost.slsExcess(.{ .part_kg = 0, .total_powder_kg = 10 }, 30));
    try equal(@as(f64, 0), try cost.slsExcess(.{ .part_kg = 0, .total_powder_kg = 0 }, 30));
}

test "SLS costs reject invalid statistics, settings and overflow" {
    const valid: cost.SlsMasses = .{ .part_kg = 2, .total_powder_kg = 10 };
    try std.testing.expectError(error.InvalidMaterialRefreshRate, cost.slsExcess(valid, 101));
    try std.testing.expectError(error.InvalidMaterialRefreshRate, cost.slsExcess(valid, std.math.nan(f64)));
    try std.testing.expectError(error.InvalidMaterialMass, cost.slsExcess(.{ .part_kg = 3, .total_powder_kg = 2 }, 30));
    try std.testing.expectError(error.InvalidMaterialMass, cost.slsExcess(.{ .part_kg = -1, .total_powder_kg = 2 }, 30));
    try std.testing.expectError(error.InvalidMaterialMass, cost.slsExcess(.{ .part_kg = 1, .total_powder_kg = std.math.inf(f64) }, 30));
    try std.testing.expectError(error.InvalidMaterialPrice, cost.sls(valid, 30, -1));
    try std.testing.expectError(error.MaterialCostOverflow, cost.sls(valid, 30, std.math.floatMax(f64)));
}

test "editor serialization retains missing prices and numeric units" {
    const text = try cost.encode(std.testing.allocator, &.{
        .{ .versionedMaterialCode = "SLA", .cost_per_mass = 149.99, .material_refresh_rate_default_pct = 0 },
        .{ .versionedMaterialCode = "SLS", .material_refresh_rate_default_pct = 30 },
    });
    defer std.testing.allocator.free(text);
    const prices = try cost.Prices.parse(std.testing.allocator, text);
    defer prices.deinit();
    try equal(@as(?f64, 149.99), prices.get("SLA").?.cost_per_mass);
    try equal(@as(?f64, null), prices.get("SLS").?.cost_per_mass);
    try equal(@as(f64, 30), prices.get("SLS").?.material_refresh_rate_default_pct);
}

test "saved prices preserve upstream units and distinguish missing from zero" {
    const prices = try cost.Prices.parse(std.testing.allocator,
        \\{"materialCostDataEntries":[
        \\{"versionedMaterialCode":"SLA","cost_per_mass":149.99,"material_refresh_rate_default_pct":0},
        \\{"versionedMaterialCode":"SLS","cost_per_mass":87.5,"material_refresh_rate_default_pct":30},
        \\{"versionedMaterialCode":"ZERO","cost_per_mass":0,"material_refresh_rate_default_pct":0},
        \\{"versionedMaterialCode":"UNSET","material_refresh_rate_default_pct":0}]}
    );
    defer prices.deinit();
    try equal(@as(?f64, 149.99), prices.get("SLA").?.cost_per_mass);
    try equal(@as(?f64, 87.5), prices.get("SLS").?.cost_per_mass);
    try equal(@as(f64, 30), prices.get("SLS").?.material_refresh_rate_default_pct);
    try equal(@as(?f64, 0), prices.get("ZERO").?.cost_per_mass);
    try equal(@as(?f64, null), prices.get("UNSET").?.cost_per_mass);
    try expect(prices.get("OTHER") == null);
}

test "invalid documents cannot supply ambiguous or invalid prices" {
    const invalid = [_][]const u8{
        "{}", "null", "{broken",
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","cost_per_mass":"120","material_refresh_rate_default_pct":0}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","cost_per_mass":null,"material_refresh_rate_default_pct":0}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","cost_per_mass":-1,"material_refresh_rate_default_pct":0}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","cost_per_mass":1e999,"material_refresh_rate_default_pct":0}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","material_refresh_rate_default_pct":101}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","material_refresh_rate_default_pct":-1}]}
        ,
        \\{"materialCostDataEntries":[{"versionedMaterialCode":"A","material_refresh_rate_default_pct":0},{"versionedMaterialCode":"A","cost_per_mass":10,"material_refresh_rate_default_pct":0}]}
        ,
    };
    for (invalid) |text| {
        if (cost.Prices.parse(std.testing.allocator, text)) |prices| {
            prices.deinit();
            return error.InvalidPricesAccepted;
        } else |_| {}
    }
}

test "one liter, generated geometry, and selected volume have distinct costs" {
    const volumes: cost.SlaVolumes = .{ .models_mm3 = 1000000, .models_and_supports_mm3 = 1250000, .selected_models_and_supports_mm3 = 400000 };
    const value = (try cost.sla(volumes, 120)).?;
    try near(@as(f64, 120), value.part, 1e-12);
    try near(@as(f64, 30), value.supports, 1e-12);
    try near(@as(f64, 150), value.total, 1e-12);
    try near(@as(f64, 48), value.selected, 1e-12);
    try expect(try cost.sla(volumes, null) == null);
    const free = (try cost.sla(volumes, 0)).?;
    try equal(@as(f64, 0), free.total);
    const empty = (try cost.sla(.{ .models_mm3 = 0, .models_and_supports_mm3 = 0, .selected_models_and_supports_mm3 = 0 }, 120)).?;
    try equal(@as(f64, 0), empty.total);
}

test "invalid native statistics never become plausible prices" {
    const valid: cost.SlaVolumes = .{ .models_mm3 = 1, .models_and_supports_mm3 = 2, .selected_models_and_supports_mm3 = 0 };
    try std.testing.expectError(error.InvalidMaterialPrice, cost.sla(valid, -1));
    try std.testing.expectError(error.InvalidMaterialPrice, cost.sla(valid, std.math.nan(f64)));
    try std.testing.expectError(error.InvalidMaterialVolume, cost.sla(.{ .models_mm3 = -1, .models_and_supports_mm3 = 2, .selected_models_and_supports_mm3 = 0 }, 1));
    try std.testing.expectError(error.InvalidMaterialVolume, cost.sla(.{ .models_mm3 = 3, .models_and_supports_mm3 = 2, .selected_models_and_supports_mm3 = 0 }, 1));
    try std.testing.expectError(error.InvalidMaterialVolume, cost.sla(.{ .models_mm3 = 1, .models_and_supports_mm3 = 2, .selected_models_and_supports_mm3 = 3 }, 1));
    try std.testing.expectError(error.MaterialCostOverflow, cost.sla(.{ .models_mm3 = std.math.floatMax(f64), .models_and_supports_mm3 = std.math.floatMax(f64), .selected_models_and_supports_mm3 = 0 }, std.math.floatMax(f64)));
}
