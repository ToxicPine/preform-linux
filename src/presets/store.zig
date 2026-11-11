//! The desktop's version-1 custom-preset file, replaced atomically through Qt.
//!
//! This layer preserves preset documents. Semantic validation and resolution of
//! their print settings belong to the preset registry, before calling upsert.
const std = @import("std");
const qt = @import("libqt6zig");
const Value = std.json.Value;
const Parsed = std.json.Parsed(Value);
const empty_document = "{\"version\":1,\"Custom\":[]}";

test {
    _ = @import("document.zig");
}

pub const Store = struct {
    allocator: std.mem.Allocator,
    path: []const u8,
    document: Parsed,

    /// Missing files start empty without creating anything. Existing malformed
    /// files fail closed so opening the application cannot silently erase them.
    pub fn open(allocator: std.mem.Allocator, path: []const u8) !Store {
        const owned_path = try allocator.dupe(u8, path);
        errdefer allocator.free(owned_path);
        const file = qt.QFile.new2(path);
        defer file.delete();
        const bytes = if (file.exists()) blk: {
            if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly)) return error.PresetStoreReadFailed;
            const data = file.readAll(allocator);
            if (file.error0() != qt.qfiledevice_enums.FileError.NoError) {
                allocator.free(data);
                return error.PresetStoreReadFailed;
            }
            break :blk data;
        } else try allocator.dupe(u8, empty_document);
        defer allocator.free(bytes);
        return .{ .allocator = allocator, .path = owned_path, .document = try parse(allocator, bytes) };
    }

    pub fn deinit(self: *Store) void {
        self.document.deinit();
        self.allocator.free(self.path);
        self.* = undefined;
    }

    /// Borrowed until the next successful mutation or deinit.
    pub fn records(self: *const Store) []const Value {
        return self.document.value.object.get("Custom").?.array.items;
    }

    pub fn find(self: *const Store, id: []const u8) !?Value {
        const key = try identifier(id);
        for (self.records()) |record| {
            if (std.mem.eql(u8, &(try recordId(record)), &key)) return record;
        }
        return null;
    }

    /// Replacing an existing UUID preserves its position. New UUIDs append.
    /// Neither borrowed input nor in-memory state changes before a successful save.
    pub fn upsert(self: *Store, record: Value) !void {
        const key = try recordId(record);
        var candidate = try self.copy();
        errdefer candidate.deinit();
        const arena = candidate.arena.allocator();
        const encoded = try std.json.Stringify.valueAlloc(self.allocator, record, .{});
        defer self.allocator.free(encoded);
        const owned = try std.json.parseFromSliceLeaky(Value, arena, encoded, .{
            .allocate = .alloc_always,
            .parse_numbers = false,
        });
        const array = &candidate.value.object.getPtr("Custom").?.array;
        var replaced = false;
        for (array.items) |*entry| {
            if (std.mem.eql(u8, &(try recordId(entry.*)), &key)) {
                entry.* = owned;
                replaced = true;
                break;
            }
        }
        if (!replaced) try array.append(owned);
        try self.commit(candidate);
    }

    /// Deleting an unknown UUID does not rewrite the file.
    pub fn remove(self: *Store, id: []const u8) !bool {
        const key = try identifier(id);
        var found: ?usize = null;
        for (self.records(), 0..) |record, index| {
            if (std.mem.eql(u8, &(try recordId(record)), &key)) {
                found = index;
                break;
            }
        }
        const index = found orelse return false;
        var candidate = try self.copy();
        errdefer candidate.deinit();
        _ = candidate.value.object.getPtr("Custom").?.array.orderedRemove(index);
        try self.commit(candidate);
        return true;
    }

    fn copy(self: *const Store) !Parsed {
        const bytes = try std.json.Stringify.valueAlloc(self.allocator, self.document.value, .{});
        defer self.allocator.free(bytes);
        return parse(self.allocator, bytes);
    }

    fn commit(self: *Store, candidate: Parsed) !void {
        const bytes = try std.json.Stringify.valueAlloc(self.allocator, candidate.value, .{ .whitespace = .indent_2 });
        defer self.allocator.free(bytes);
        const file = qt.QSaveFile.new(self.path);
        defer file.delete();
        // A direct-write fallback could truncate the only saved copy.
        file.setDirectWriteFallback(false);
        if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.WriteOnly)) return error.PresetStoreWriteFailed;
        if (file.write3(bytes) != @as(i64, @intCast(bytes.len))) {
            file.cancelWriting();
            return error.PresetStoreWriteFailed;
        }
        if (!file.commit()) return error.PresetStoreCommitFailed;
        self.document.deinit();
        self.document = candidate;
    }
};

fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Parsed {
    // Keep numeric lexemes, including future fields larger than f64/i64, intact.
    const document = try std.json.parseFromSlice(Value, allocator, bytes, .{
        .allocate = .alloc_always,
        .parse_numbers = false,
    });
    errdefer document.deinit();
    if (document.value != .object) return error.InvalidPresetStore;
    const version = document.value.object.get("version") orelse return error.InvalidPresetStore;
    if (version != .number_string or !std.mem.eql(u8, version.number_string, "1")) return error.UnsupportedPresetStoreVersion;
    const custom = document.value.object.get("Custom") orelse return error.InvalidPresetStore;
    if (custom != .array) return error.InvalidPresetStore;
    var ids: std.AutoHashMap([16]u8, void) = .init(allocator);
    defer ids.deinit();
    for (custom.array.items) |record| {
        const entry = try ids.getOrPut(try recordId(record));
        if (entry.found_existing) return error.DuplicatePresetId;
    }
    return document;
}

fn recordId(record: Value) ![16]u8 {
    if (record != .object) return error.InvalidPresetRecord;
    const id = record.object.get("id") orelse return error.MissingPresetId;
    if (id != .string) return error.InvalidPresetId;
    return identifier(id.string);
}

fn identifier(text: []const u8) ![16]u8 {
    const id = qt.QUuid.new6(text);
    defer id.delete();
    if (id.isNull()) return error.InvalidPresetId;
    const bytes = id.toRfc4122(std.heap.c_allocator);
    defer std.heap.c_allocator.free(bytes);
    var result: [16]u8 = undefined;
    @memcpy(&result, bytes);
    return result;
}

test "preset file envelope rejects corruption, unsupported versions and duplicate UUIDs" {
    const allocator = std.testing.allocator;
    const valid = try parse(allocator, empty_document);
    valid.deinit();
    try std.testing.expectError(error.InvalidPresetStore, parse(allocator, "[]"));
    try std.testing.expectError(error.InvalidPresetStore, parse(allocator, "{\"version\":1}"));
    try std.testing.expectError(error.UnsupportedPresetStoreVersion, parse(allocator, "{\"version\":2,\"Custom\":[]}"));
    try std.testing.expectError(error.InvalidPresetStore, parse(allocator, "{\"version\":1,\"Custom\":{}}"));
    try std.testing.expectError(error.InvalidPresetId, parse(allocator, "{\"version\":1,\"Custom\":[{\"id\":\"invalid\"}]}"));
    try std.testing.expectError(error.DuplicatePresetId, parse(allocator, "{\"version\":1,\"Custom\":[{\"id\":\"{AAAAAAAA-1234-4321-9876-123456789ABC}\"},{\"id\":\"aaaaaaaa-1234-4321-9876-123456789abc\"}]}"));
}

test "custom presets round-trip Unicode, unknown data and exact numeric values" {
    const allocator = std.testing.allocator;
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    const path = directory.filePath(allocator, "presets.json");
    defer allocator.free(path);
    const first = try std.json.parseFromSlice(Value, allocator, "{\"id\":\"{aaaaaaaa-1234-4321-9876-123456789abc}\",\"name\":\"模型 – зубы\",\"GlobalSettings\":{\"future\":18446744073709551615},\"ModelSettings\":{\"scale\":1.0000000000000001},\"extra\":[true,null]}", .{ .parse_numbers = false });
    defer first.deinit();
    var store = try Store.open(allocator, path);
    defer store.deinit();
    try std.testing.expect(!qt.QFile.exists2(path));
    try store.upsert(first.value);
    const second = try std.json.parseFromSlice(Value, allocator, "{\"id\":\"bbbbbbbb-1234-4321-9876-123456789abc\",\"name\":\"Second\"}", .{});
    defer second.deinit();
    try store.upsert(second.value);
    try std.testing.expectEqual(@as(usize, 2), store.records().len);
    var reopened = try Store.open(allocator, path);
    defer reopened.deinit();
    const record = (try reopened.find("AAAAAAAA-1234-4321-9876-123456789ABC")).?;
    try std.testing.expectEqualStrings("模型 – зубы", record.object.get("name").?.string);
    try std.testing.expectEqualStrings("18446744073709551615", record.object.get("GlobalSettings").?.object.get("future").?.number_string);
    try std.testing.expectEqualStrings("1.0000000000000001", record.object.get("ModelSettings").?.object.get("scale").?.number_string);
    try std.testing.expectEqual(@as(usize, 2), record.object.get("extra").?.array.items.len);
    try reopened.upsert(first.value);
    try std.testing.expectEqual(@as(usize, 2), reopened.records().len);
    try std.testing.expect(try reopened.remove("AAAAAAAA-1234-4321-9876-123456789ABC"));
    try std.testing.expect(!(try reopened.remove("aaaaaaaa-1234-4321-9876-123456789abc")));
    try std.testing.expectEqualStrings("Second", reopened.records()[0].object.get("name").?.string);
    var after_delete = try Store.open(allocator, path);
    defer after_delete.deinit();
    try std.testing.expectEqual(@as(usize, 1), after_delete.records().len);
}

test "a failed preset save leaves the live document unchanged" {
    const allocator = std.testing.allocator;
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    const path = directory.filePath(allocator, "missing/presets.json");
    defer allocator.free(path);
    var store = try Store.open(allocator, path);
    defer store.deinit();
    const record = try std.json.parseFromSlice(Value, allocator, "{\"id\":\"aaaaaaaa-1234-4321-9876-123456789abc\"}", .{});
    defer record.deinit();
    try std.testing.expectError(error.PresetStoreWriteFailed, store.upsert(record.value));
    try std.testing.expectEqual(@as(usize, 0), store.records().len);
    try std.testing.expect(!qt.QFile.exists2(path));
}

test "a short write preserves an existing preset file and live record" {
    const c = @cImport({
        @cInclude("sys/resource.h");
        @cInclude("signal.h");
    });
    const allocator = std.testing.allocator;
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    const path = directory.filePath(allocator, "presets.json");
    defer allocator.free(path);
    var store = try Store.open(allocator, path);
    defer store.deinit();
    const original = try std.json.parseFromSlice(Value, allocator, "{\"id\":\"aaaaaaaa-1234-4321-9876-123456789abc\",\"name\":\"Saved\"}", .{});
    defer original.deinit();
    try store.upsert(original.value);
    const before_file = qt.QFile.new2(path);
    defer before_file.delete();
    try std.testing.expect(before_file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly));
    const before = before_file.readAll(allocator);
    defer allocator.free(before);
    before_file.close();
    const changed = try std.json.parseFromSlice(Value, allocator, "{\"id\":\"aaaaaaaa-1234-4321-9876-123456789abc\",\"name\":\"Unsaved change\"}", .{});
    defer changed.deinit();
    {
        // Force an actual partial disk write, including when tests run as root.
        // Ignore SIGXFSZ only while exercising the corresponding EFBIG error.
        var previous_limit: c.struct_rlimit = undefined;
        if (c.getrlimit(c.RLIMIT_FSIZE, &previous_limit) != 0) return error.GetFileSizeLimitFailed;
        const handler = struct {
            fn ignore(_: c_int) callconv(.c) void {}
        };
        const previous_handler = c.signal(c.SIGXFSZ, handler.ignore);
        defer _ = c.signal(c.SIGXFSZ, previous_handler);
        const limit: c.struct_rlimit = .{ .rlim_cur = 8, .rlim_max = previous_limit.rlim_max };
        if (c.setrlimit(c.RLIMIT_FSIZE, &limit) != 0) return error.SetFileSizeLimitFailed;
        defer if (c.setrlimit(c.RLIMIT_FSIZE, &previous_limit) != 0) @panic("Cannot restore file size limit");
        if (store.upsert(changed.value)) {
            return error.ShortWriteUnexpectedlySucceeded;
        } else |err| {
            try std.testing.expect(err == error.PresetStoreWriteFailed or err == error.PresetStoreCommitFailed);
        }
    }
    try std.testing.expectEqualStrings("Saved", store.records()[0].object.get("name").?.string);
    const after_file = qt.QFile.new2(path);
    defer after_file.delete();
    try std.testing.expect(after_file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly));
    const after = after_file.readAll(allocator);
    defer allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
}

test "opening a newer preset file preserves its contents" {
    const allocator = std.testing.allocator;
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    const path = directory.filePath(allocator, "presets.json");
    defer allocator.free(path);
    const bytes = "{\"version\":2,\"Custom\":[],\"future\":\"keep this\"}";
    const file = qt.QFile.new2(path);
    defer file.delete();
    try std.testing.expect(file.open(qt.qiodevicebase_enums.OpenModeFlag.WriteOnly));
    try std.testing.expectEqual(@as(i64, bytes.len), file.write3(bytes));
    file.close();
    try std.testing.expectError(error.UnsupportedPresetStoreVersion, Store.open(allocator, path));
    try std.testing.expect(file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly));
    const after = file.readAll(allocator);
    defer allocator.free(after);
    try std.testing.expectEqualStrings(bytes, after);
}
