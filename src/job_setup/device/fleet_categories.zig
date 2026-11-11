//! Group present devices by native machine identity and distinct material names.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
const data = @import("data.zig");
const category = @import("fleet_category.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Group = struct {
    key: []const u8,
    id: qt.QVariant,
    product: qt.QVariant,
    count: i32 = 0,
    materials: std.ArrayList([]const u8) = .empty,

    fn less(_: void, a: Group, b: Group) bool {
        return stringLess({}, a.key, b.key);
    }
};
fn stringLess(_: void, a: []const u8, b: []const u8) bool {
    const left = qt.QVariant.new24(a);
    defer left.delete();
    const right = qt.QVariant.new24(b);
    defer right.delete();
    var order: i32 = 0;
    // Preserve Qt's case-sensitive UTF-16 ordering, including non-BMP names.
    if (!qt.QMetaType.compare2(left.constData(), right.constData(), Type.QString, &order)) unreachable;
    return order < 0;
}
fn releaseMap(fields: *std.array_hash_map.String(qt.QVariant)) void {
    for (fields.keys()) |key| allocator.free(key);
    for (fields.values()) |value| value.delete();
    fields.deinit(allocator);
}
fn field(fields: std.array_hash_map.String(qt.QVariant), name: []const u8) !qt.QVariant {
    return fields.get(name) orelse error.NativeFleetMemberFieldMissing;
}

pub fn collect(provider: qt.QObject, membership: qt.QVariant) !Snapshot {
    if (membership.typeId() != Type.QVariantMap) return error.ExpectedFleetMembershipMap;
    if (provider.ptr == null or !provider.inherits("PreForm::Printer::I_PrinterListProvider")) return error.ExpectedPrinterListProvider;
    const library = try native_context.library();
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    var groups: std.ArrayList(Group) = .empty;
    errdefer for (groups.items) |group| {
        group.id.delete();
        group.product.delete();
    };
    var members = membership.toMap(allocator);
    defer releaseMap(&members);
    for (members.keys(), members.values()) |machine_id, serials| {
        if (serials.typeId() != Type.QStringList and serials.typeId() != Type.QVariantList)
            return error.ExpectedFleetSerialList;
        const machine = qt.QVariant.new24(machine_id);
        defer machine.delete();
        const names = serials.toList(allocator);
        defer allocator.free(names);
        defer for (names) |name| name.delete();
        for (names) |serial| {
            if (serial.typeId() != Type.QString) return error.ExpectedFleetSerialString;
            var source = try data.find(provider, machine, serial) orelse continue;
            defer source.release(library);
            const row = try data.member(.{ .ptr = @ptrCast(source.object.?) });
            defer row.delete();
            var fields = row.toMap(allocator);
            defer releaseMap(&fields);
            const key = (try field(fields, "machineKey")).toString(arena);
            var position: ?usize = null;
            for (groups.items, 0..) |group, index| if (std.mem.eql(u8, group.key, key)) {
                position = index;
                break;
            };
            if (position == null) {
                const id = qt.QVariant.new3(try field(fields, "machineTypeId"));
                errdefer id.delete();
                const product = qt.QVariant.new3(try field(fields, "productName"));
                errdefer product.delete();
                position = groups.items.len;
                try groups.append(arena, .{ .key = key, .id = id, .product = product });
            }
            const group = &groups.items[position.?];
            group.count = std.math.add(i32, group.count, 1) catch return error.FleetDeviceCountOverflow;
            if (fields.get("material")) |value| {
                const name = value.toString(arena);
                var duplicate = false;
                for (group.materials.items) |present| if (std.mem.eql(u8, present, name)) {
                    duplicate = true;
                    break;
                };
                if (!duplicate) try group.materials.append(arena, name);
            }
        }
    }
    std.mem.sort(Group, groups.items, {}, Group.less);
    for (groups.items) |*group| {
        std.mem.sort([]const u8, group.materials.items, {}, stringLess);
    }
    return .{ .arena = arena_state, .groups = groups.items };
}

/// The desktop captures group data on printer state changes. Property reads
/// create independent constant QObject rows from that captured native state.
pub const Snapshot = struct {
    arena: std.heap.ArenaAllocator,
    groups: []Group,

    pub fn empty() Snapshot {
        return .{ .arena = std.heap.ArenaAllocator.init(allocator), .groups = &.{} };
    }
    pub fn deinit(self: *Snapshot) void {
        for (self.groups) |group| {
            group.id.delete();
            group.product.delete();
        }
        self.arena.deinit();
    }
    pub fn models(self: *const Snapshot, parent: qt.QObject) !qt.QVariant {
        const staging = qt.QObject.new();
        defer staging.delete();
        var objects: std.ArrayList(qt.QObject) = .empty;
        defer objects.deinit(allocator);
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        defer for (values.items) |value| value.delete();
        for (self.groups) |group| {
            const names = qt.QVariant.new25(allocator, if (group.materials.items.len == 0) &.{"--"} else group.materials.items);
            defer names.delete();
            const model = try category.create(staging, group.id, group.product, names, group.count);
            try objects.append(allocator, model.object);
            const value = qml.variant(Type.QObjectStar, @ptrCast(&model.object.ptr));
            errdefer value.delete();
            try values.append(allocator, value);
        }
        const result = qt.QVariant.new20(values.items);
        for (objects.items) |object| object.setParent(parent);
        return result;
    }
};

pub fn snapshot(parent: qt.QObject, provider: qt.QObject, membership: qt.QVariant) !qt.QVariant {
    var captured = try collect(provider, membership);
    defer captured.deinit();
    return captured.models(parent);
}
