//! Decode the desktop preset's optional support fields for native validation.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;

pub const Overrides = extern struct {
    numbers: [7]f64 = @splat(0),
    present: u32 = 0,
    raft_type: i32 = 0,
    booleans: u32 = 0,
    structure: i32 = 0,
};

pub const Applied = extern struct {
    density: f64,
    point_size: f64,
    raft_type: i32,
    flags: u32,
};

/// Convert an already resolved preset to the seven fields applied to native
/// knobs. BP2 additionally selects the material's raft-thickness upper bound.
pub fn applied(value: qt.QVariant, bp2: bool) !Applied {
    var map = value.toMap(allocator);
    defer {
        for (map.keys()) |key| allocator.free(key);
        for (map.values()) |item| item.delete();
        map.deinit(allocator);
    }
    const density = try numeric(map.get("density") orelse return error.UnresolvedPresetSupportSettings);
    const point = try numeric(map.get("pointSize") orelse return error.UnresolvedPresetSupportSettings);
    const raft = try numeric(map.get("raftType") orelse return error.UnresolvedPresetSupportSettings);
    if (raft != 0 and raft != 1 and raft != 2) return error.InvalidRaftType;
    var result: Applied = .{ .density = density, .point_size = point, .raft_type = @intFromFloat(raft), .flags = if (bp2) 16 else 0 };
    inline for (.{ "labelRaft", "internalSupports", "bundledSupports", "useBreakawaySupports" }, 0..) |key, index| {
        const item = map.get(key) orelse return error.UnresolvedPresetSupportSettings;
        if (item.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidSupportBoolean;
        if (item.toBool()) result.flags |= @as(u32, 1) << index;
    }
    return result;
}

fn numeric(value: qt.QVariant) !f64 {
    switch (value.typeId()) {
        qt.qmetatype_enums.Type.Double, qt.qmetatype_enums.Type.Float, qt.qmetatype_enums.Type.Int, qt.qmetatype_enums.Type.UInt, qt.qmetatype_enums.Type.LongLong, qt.qmetatype_enums.Type.ULongLong => {},
        else => return error.InvalidSupportNumber,
    }
    var ok = false;
    const number = value.toDouble1(&ok);
    if (!ok or !std.math.isFinite(number)) return error.InvalidSupportNumber;
    return number;
}

/// The upstream preset replaces exactly these seven legacy fields. Remaining
/// model settings retain their values, including unknown fields and nested maps.
pub fn applyLegacy(resolved: qt.QVariant, input: qt.QVariant) !qt.QVariant {
    var source = resolved.toMap(allocator);
    defer {
        for (source.keys()) |key| allocator.free(key);
        for (source.values()) |item| item.delete();
        source.deinit(allocator);
    }
    var target = input.toMap(allocator);
    defer {
        for (target.keys()) |key| allocator.free(key);
        for (target.values()) |item| item.delete();
        target.deinit(allocator);
    }
    try target.ensureUnusedCapacity(allocator, 7);
    inline for (.{ "raftType", "labelRaft", "useBreakawaySupports", "density", "pointSize", "internalSupports", "bundledSupports" }) |key| {
        const value = source.get(key) orelse return error.UnresolvedPresetSupportSettings;
        if (target.getPtr(key)) |slot| {
            slot.delete();
            slot.* = qt.QVariant.new3(value);
        } else {
            target.putAssumeCapacity(try allocator.dupe(u8, key), qt.QVariant.new3(value));
        }
    }
    return qt.QVariant.new22(allocator, target);
}

/// Schema validation precedes decoding. Check the additional bundled-support
/// field too: upstream parses it even though its schema omits that property.
pub fn decode(value: qt.QVariant) !Overrides {
    var map = value.toMap(allocator);
    defer {
        for (map.keys()) |key| allocator.free(key);
        for (map.values()) |item| item.delete();
        map.deinit(allocator);
    }
    var result: Overrides = .{};
    inline for (.{ "density", "touchpoint_size_mm", "raft_thickness_mm", "slope_multiplier", "height_above_raft_mm", "z_compression_correction_mm", "early_layer_merge_mm" }, 0..) |key, index| {
        if (map.get(key)) |item| {
            var ok = false;
            const number = item.toDouble1(&ok);
            if (!ok or !std.math.isFinite(number)) return error.InvalidSupportNumber;
            result.numbers[index] = number;
            result.present |= @as(u32, 1) << index;
        }
    }
    inline for (.{ "raft_label_enabled", "internal_supports_enabled", "bundled_supports_enabled", "breakaway_structure_enabled" }, 0..) |key, index| {
        if (map.get(key)) |item| {
            if (item.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidSupportBoolean;
            result.present |= @as(u32, 1) << (7 + index);
            if (item.toBool()) result.booleans |= @as(u32, 1) << index;
        }
    }
    const raft = map.get("raft_type") orelse return error.MissingRaftType;
    const name = raft.toString(allocator);
    defer allocator.free(name);
    result.raft_type = if (std.mem.eql(u8, name, "FULL_RAFT")) 0 else if (std.mem.eql(u8, name, "MINI_RAFTS")) 1 else if (std.mem.eql(u8, name, "NONE")) 2 else return error.InvalidRaftType;
    if (map.get("support_structure_override")) |item| {
        const structure = item.toString(allocator);
        defer allocator.free(structure);
        result.structure = if (std.mem.eql(u8, structure, "None")) 0 else if (std.mem.eql(u8, structure, "Lattice")) 1 else return error.InvalidSupportStructure;
    }
    return result;
}
