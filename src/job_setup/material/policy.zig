//! Assemble compatible native settings into the desktop material-card catalog.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const profiles = @import("../../print_settings/resolver.zig");
const catalog = @import("catalog.zig");
const material = @import("card.zig");
const groups = @import("group.zig");
const versions = @import("version.zig");
const selection = @import("selection.zig");
const Identity = @import("identity.zig").Identity;
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

const Fields = struct {
    values: std.array_hash_map.String(qt.QVariant),
    fn init(value: qt.QVariant) Fields {
        return .{ .values = value.toMap(allocator) };
    }
    fn deinit(self: *Fields) void {
        for (self.values.keys()) |key| allocator.free(key);
        for (self.values.values()) |value| value.delete();
        self.values.deinit(allocator);
    }
    fn get(self: Fields, key: []const u8) !qt.QVariant {
        return self.values.get(key) orelse error.NativeMaterialCatalogFieldMissing;
    }
    fn text(self: Fields, arena: std.mem.Allocator, key: []const u8) ![]const u8 {
        return (try self.get(key)).toString(arena);
    }
};
const Candidate = struct { profile: qt.QObject, version: *versions.Version, code: []const u8 };
const Family = struct {
    name: []const u8,
    base: []const u8,
    group: []const u8,
    custom: bool,
    candidates: std.ArrayList(Candidate) = .empty,
    fn lessThan(_: void, a: Family, b: Family) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }
    fn chosen(self: Family, incoming: []const u8) Candidate {
        for (self.candidates.items) |candidate| if (std.mem.eql(u8, candidate.code, incoming)) return candidate;
        return self.candidates.items[self.candidates.items.len - 1];
    }
    fn list(self: Family) !qt.QVariant {
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        defer for (values.items) |value| value.delete();
        for (self.candidates.items) |candidate| {
            const value = qml.variant(Type.QObjectStar, @ptrCast(&candidate.profile.ptr));
            errdefer value.delete();
            try values.append(allocator, value);
        }
        return qt.QVariant.new20(values.items);
    }
};
const Card = struct {
    model: *material.Card,
    title: []const u8,
    categories: []const i32,
    fn lessThan(_: void, a: Card, b: Card) bool {
        return std.mem.lessThan(u8, a.title, b.title);
    }
};
fn map(comptime keys: anytype, values: []const qt.QVariant) !qt.QVariant {
    var fields: std.array_hash_map.String(qt.QVariant) = .empty;
    defer fields.deinit(allocator);
    inline for (keys, 0..) |key, index| try fields.put(allocator, key, values[index]);
    return qt.QVariant.new22(allocator, fields);
}
fn candidateLess(_: void, a: Candidate, b: Candidate) bool {
    return versions.Number.lessThan({}, a.version.number, b.version.number);
}
fn categories(arena: std.mem.Allocator, asset: Fields) ![]const i32 {
    const values = (try asset.get("categories")).toList(allocator);
    defer allocator.free(values);
    defer for (values) |value| value.delete();
    const result = try arena.alloc(i32, values.len);
    for (values, result) |value, *destination| destination.* = value.toInt();
    return result;
}
fn presentation(title: []const u8, asset: Fields, link: Fields, custom: bool) !qt.QVariant {
    const name = qt.QVariant.new24(title);
    defer name.delete();
    const empty = qt.QVariant.new24("");
    defer empty.delete();
    const unknown = qt.QVariant.new24("qrc:/lib/UI/icons/JobSetup/Materials/Experimental/UnknownMaterial.jpg");
    defer unknown.delete();
    const is_custom = qt.QVariant.new8(custom);
    defer is_custom.delete();
    return map(.{ "title", "description", "iconUrl", "learnMoreUrl", "isCustom" }, &.{ name, asset.values.get("description") orelse empty, asset.values.get("iconUrl") orelse unknown, link.values.get("learnMoreUrl") orelse empty, is_custom });
}

/// Preserve compatible incoming identity, then native remembered/newest family
/// version, then the SDK default when the family itself is unavailable.
pub fn create(parent: qt.QObject, machine: qt.QVariant, dental: bool, incoming: Identity) !*selection.Selection {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const scratch = qt.QObject.new();
    defer scratch.delete();
    const input = try profiles.availableProfiles(machine);
    defer input.delete();
    const rows = input.toList(allocator);
    defer allocator.free(rows);
    defer for (rows) |row| row.delete();
    const incoming_code = incoming.code.toString(arena);
    const incoming_name = if (incoming.name) |name| name.toString(arena) else null;
    var families: std.ArrayList(Family) = .empty;
    for (rows) |row| {
        var fields = Fields.init(row);
        defer fields.deinit();
        const code = try fields.text(arena, "versionedMaterialCode");
        const name = try fields.text(arena, "materialName");
        const base = try fields.text(arena, "baseCode");
        const group = try fields.text(arena, "group");
        var position: ?usize = null;
        for (families.items, 0..) |family, index| if (std.mem.eql(u8, family.name, name)) {
            if (!std.mem.eql(u8, family.group, group)) return error.AmbiguousMaterialFamily;
            position = index;
            break;
        };
        if (position == null) {
            position = families.items.len;
            try families.append(arena, .{ .name = name, .base = base, .group = group, .custom = (try fields.get("source")).toInt() == 1 });
        }
        const family = &families.items[position.?];
        var duplicate = false;
        for (family.candidates.items) |candidate| if (std.mem.eql(u8, candidate.code, code)) {
            duplicate = true;
            break;
        };
        if (duplicate) continue;
        const id = qt.QVariant.new3(try fields.get("id"));
        defer id.delete();
        if (!id.convert2(Type.QString)) return error.InvalidPrintSettingUuid;
        const profile = try profiles.findProfile(id);
        profile.setParent(scratch);
        const version = try versions.create(scratch, @ptrCast(profile.ptr));
        try family.candidates.append(arena, .{ .profile = profile, .version = version, .code = code });
    }
    std.mem.sort(Family, families.items, {}, Family.lessThan);
    var base_codes: std.ArrayList([]const u8) = .empty;
    var group_names: std.ArrayList([]const u8) = .empty;
    var compatible_incoming = false;
    for (families.items) |*family| {
        std.mem.sort(Candidate, family.candidates.items, {}, candidateLess);
        for (family.candidates.items) |candidate| if (std.mem.eql(u8, candidate.code, incoming_code)) {
            if (incoming_name) |name| if (!std.mem.eql(u8, name, family.name)) return error.InconsistentMaterialSelectionIdentity;
            compatible_incoming = true;
        };
        try base_codes.append(arena, family.base);
        if (family.group.len > 0) {
            var seen = false;
            for (group_names.items) |group| if (std.mem.eql(u8, group, family.group)) {
                seen = true;
            };
            if (!seen) try group_names.append(arena, family.group);
        }
    }
    const codes_value = qt.QVariant.new25(allocator, base_codes.items);
    defer codes_value.delete();
    const groups_value = qt.QVariant.new25(allocator, group_names.items);
    defer groups_value.delete();
    const assets = try catalog.assets(codes_value, groups_value, dental);
    defer assets.delete();
    var asset_fields = Fields.init(assets);
    defer asset_fields.deinit();
    var material_assets = Fields.init(try asset_fields.get("materials"));
    defer material_assets.deinit();
    var group_assets = Fields.init(try asset_fields.get("groups"));
    defer group_assets.deinit();
    const selected = if (compatible_incoming) qt.QVariant.new3(incoming.code) else value: {
        if (incoming_name) |name| for (families.items) |family| {
            if (!std.mem.eql(u8, family.name, name)) continue;
            if (try catalog.lastUsedCode(incoming.name.?)) |remembered| {
                defer remembered.delete();
                const code = remembered.toString(arena);
                for (family.candidates.items) |candidate| if (std.mem.eql(u8, candidate.code, code))
                    break :value qt.QVariant.new3(candidate.version.code);
            }
            break :value qt.QVariant.new3(family.candidates.items[family.candidates.items.len - 1].version.code);
        };

        const profile = try catalog.defaultProfile(machine) orelse break :value qt.QVariant.new24("");
        defer profile.delete();
        break :value profile.property("versionedMaterialCode");
    };
    defer selected.delete();
    const result = try selection.createEmpty(parent, selected);
    errdefer result.object.delete();
    var cards: std.ArrayList(Card) = .empty;
    for (families.items) |family| {
        if (family.group.len != 0) continue;
        var asset = Fields.init(try material_assets.get(family.base));
        defer asset.deinit();
        const appearance = try presentation(family.name, asset, asset, family.custom);
        defer appearance.delete();
        const candidates = try family.list();
        defer candidates.delete();
        const chosen = family.chosen(incoming_code).version.code;
        const card = try material.create(scratch, candidates, appearance, chosen);
        try cards.append(arena, .{ .model = card, .title = family.name, .categories = try categories(arena, asset) });
    }
    for (group_names.items) |group_name| {
        var shades: std.ArrayList(qt.QVariant) = .empty;
        defer shades.deinit(allocator);
        defer for (shades.items) |shade| shade.delete();
        var first: ?Family = null;
        var chosen: ?qt.QVariant = null;
        for (families.items) |family| {
            if (!std.mem.eql(u8, family.group, group_name)) continue;
            if (first == null) first = family;
            const candidate = family.chosen(incoming_code);
            if (chosen == null or std.mem.eql(u8, candidate.code, incoming_code)) chosen = candidate.version.code;
            var asset = Fields.init(try material_assets.get(family.base));
            defer asset.deinit();
            const last_space = std.mem.lastIndexOfScalar(u8, family.name, ' ');
            const label = qt.QVariant.new24(if (last_space) |index| family.name[index + 1 ..] else family.name);
            defer label.delete();
            const droplet = qt.QVariant.new24("");
            defer droplet.delete();
            const candidates = try family.list();
            defer candidates.delete();
            const shade = try map(.{ "materialShade", "dropletUrl", "profiles" }, &.{ label, asset.values.get("iconUrl") orelse droplet, candidates });
            errdefer shade.delete();
            try shades.append(allocator, shade);
        }
        var asset = Fields.init(try group_assets.get(group_name));
        defer asset.deinit();
        var link = Fields.init(try material_assets.get(first.?.base));
        defer link.deinit();
        const appearance = try presentation(group_name, asset, link, first.?.custom);
        defer appearance.delete();
        const shade_values = qt.QVariant.new20(shades.items);
        defer shade_values.delete();
        const card = try groups.create(scratch, shade_values, appearance, chosen.?);
        try cards.append(arena, .{ .model = &card.base, .title = group_name, .categories = try categories(arena, asset) });
    }
    std.mem.sort(Card, cards.items, {}, Card.lessThan);
    const order = (try asset_fields.get("orderedCategories")).toList(allocator);
    defer allocator.free(order);
    defer for (order) |entry| entry.delete();
    for (order) |entry| {
        const category_id = entry.toInt();
        var category: ?*selection.Category = null;
        for (cards.items) |card| {
            if (std.mem.indexOfScalar(i32, card.categories, category_id) == null) continue;
            if (category == null) {
                const name = try categoryName(category_id);
                defer name.delete();
                category = try result.addCategory(name);
            }
            try category.?.addSnapshot(card.model, result.code);
        }
    }
    return result;
}
fn categoryName(id: i32) !qt.QVariant {
    const text: [:0]const u8 = switch (id) {
        0 => "Recently Used",
        1 => "All Materials",
        2 => "General Purpose",
        3 => "Engineering",
        4 => "Dental",
        5 => "Casting",
        6 => "Medical",
        7 => return qt.QVariant.new24("Form X"),
        8 => "Powder",
        9 => "Other",
        else => return error.UnknownMaterialCategory,
    };
    const translated = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::SelectMaterialStep", text);
    defer allocator.free(translated);
    return qt.QVariant.new24(translated);
}
