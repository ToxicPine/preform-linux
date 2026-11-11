//! Ordered FAS records in the desktop's atomic version-1 profile registry.
const std = @import("std");
const qt = @import("libqt6zig");
const profile = @import("profile.zig");
const allocator = std.heap.c_allocator;

pub const Entry = struct {
    text: []const u8,
    metadata: qt.QVariant,
    id: []const u8,
    name: []const u8,
    description: []const u8,

    pub fn parse(text: []const u8) !Entry {
        const metadata = try profile.metadata(text) orelse return error.InvalidSupportProfile;
        errdefer metadata.delete();
        var fields = metadata.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        const bytes = try allocator.dupe(u8, text);
        errdefer allocator.free(bytes);
        const id = fields.get("id").?.toString(allocator);
        errdefer allocator.free(id);
        const name = fields.get("name").?.toString(allocator);
        errdefer allocator.free(name);
        return .{ .text = bytes, .metadata = metadata, .id = id, .name = name, .description = fields.get("description").?.toString(allocator) };
    }
    pub fn deinit(self: Entry) void {
        allocator.free(self.text);
        self.metadata.delete();
        allocator.free(self.id);
        allocator.free(self.name);
        allocator.free(self.description);
    }
    pub fn renamed(self: Entry, name: []const u8) !Entry {
        const document = try std.json.parseFromSlice(std.json.Value, allocator, self.text, .{ .parse_numbers = false });
        defer document.deinit();
        const metadata = document.value.object.getPtr("metadata") orelse return error.InvalidSupportProfile;
        // The parsed document borrows strings. Keep the caller's name alive
        // through serialization, preserving every other FAS field unchanged.
        try metadata.object.put(document.arena.allocator(), "name", .{ .string = name });
        const bytes = try std.json.Stringify.valueAlloc(allocator, document.value, .{});
        defer allocator.free(bytes);
        return parse(bytes);
    }
    pub fn updated(self: Entry, settings: []const u8) !Entry {
        const original = try std.json.parseFromSlice(std.json.Value, allocator, self.text, .{ .parse_numbers = false });
        defer original.deinit();
        var candidate = try std.json.parseFromSlice(std.json.Value, allocator, settings, .{ .parse_numbers = false });
        defer candidate.deinit();
        // Updating the settings keeps the original Metadata, including its
        // optional dynamic feature flag, just as the desktop's native capture.
        try candidate.value.object.put(candidate.arena.allocator(), "metadata", original.value.object.get("metadata").?);
        const bytes = try std.json.Stringify.valueAlloc(allocator, candidate.value, .{});
        defer allocator.free(bytes);
        return parse(bytes);
    }
};

pub const Store = struct {
    const Edit = union(enum) {
        append: Entry,
        replace: struct { index: usize, entry: Entry },
        remove: usize,
    };

    path: []const u8,
    entries: std.ArrayList(Entry) = .empty,

    pub fn open(path: []const u8) !Store {
        var self = Store{ .path = try allocator.dupe(u8, path) };
        errdefer self.deinit();
        const file = qt.QFile.new2(path);
        defer file.delete();
        // The original treats an absent or unreadable file as an empty registry.
        // A readable but malformed file disables saved profiles instead.
        if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly)) return self;
        const bytes = file.readAll(allocator);
        defer allocator.free(bytes);
        if (file.error0() != qt.qfiledevice_enums.FileError.NoError) return error.SupportProfileStoreReadFailed;
        const document = try std.json.parseFromSlice(std.json.Value, allocator, bytes, .{ .parse_numbers = false });
        defer document.deinit();
        if (document.value != .object) return error.InvalidSupportProfileStore;
        if (document.value.object.get("version")) |version| {
            if (version != .number_string or !std.mem.eql(u8, version.number_string, "1")) return error.UnsupportedSupportProfileStoreVersion;
        }
        const custom = document.value.object.get("Custom") orelse return error.InvalidSupportProfileStore;
        if (custom != .array) return error.InvalidSupportProfileStore;
        for (custom.array.items) |record| {
            const text = try std.json.Stringify.valueAlloc(allocator, record, .{});
            defer allocator.free(text);
            const entry = try Entry.parse(text);
            errdefer entry.deinit();
            if (self.find(entry.id) != null) return error.DuplicateSupportProfileId;
            try self.entries.append(allocator, entry);
        }
        return self;
    }
    pub fn deinit(self: *Store) void {
        for (self.entries.items) |entry| entry.deinit();
        self.entries.deinit(allocator);
        allocator.free(self.path);
    }
    pub fn find(self: *const Store, id: []const u8) ?usize {
        for (self.entries.items, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, id)) return index;
        }
        return null;
    }
    /// Consumes the entry only on success. Disk and memory change together.
    pub fn put(self: *Store, entry: Entry) !void {
        const index = self.find(entry.id);
        if (index == null) try self.entries.ensureUnusedCapacity(allocator, 1);
        const edit: Edit = if (index) |position|
            .{ .replace = .{ .index = position, .entry = entry } }
        else
            .{ .append = entry };
        try self.write(edit);
        if (index) |position| {
            self.entries.items[position].deinit();
            self.entries.items[position] = entry;
        } else self.entries.appendAssumeCapacity(entry);
    }
    pub fn remove(self: *Store, index: usize) !void {
        try self.write(.{ .remove = index });
        self.entries.orderedRemove(index).deinit();
    }
    fn write(self: *Store, edit: Edit) !void {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const temporary = arena.allocator();
        var records: std.ArrayList(std.json.Value) = .empty;
        for (self.entries.items, 0..) |entry, position| {
            const candidate = switch (edit) {
                .append => entry,
                .replace => |replacement| if (replacement.index == position) replacement.entry else entry,
                .remove => |removed| if (removed == position) continue else entry,
            };
            try records.append(temporary, try std.json.parseFromSliceLeaky(std.json.Value, temporary, candidate.text, .{ .parse_numbers = false }));
        }
        switch (edit) {
            .append => |entry| try records.append(temporary, try std.json.parseFromSliceLeaky(std.json.Value, temporary, entry.text, .{ .parse_numbers = false })),
            .replace, .remove => {},
        }
        const bytes = try std.json.Stringify.valueAlloc(temporary, .{ .version = @as(u8, 1), .Custom = records.items }, .{ .whitespace = .indent_2 });
        const parent = qt.QFileInfo.new2(self.path);
        defer parent.delete();
        const directory = parent.dir();
        defer directory.delete();
        if (!directory.mkpath(".")) return error.SupportProfileStoreWriteFailed;
        const file = qt.QSaveFile.new(self.path);
        defer file.delete();
        file.setDirectWriteFallback(false);
        if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.WriteOnly)) return error.SupportProfileStoreWriteFailed;
        if (file.write3(bytes) != @as(i64, @intCast(bytes.len))) {
            file.cancelWriting();
            return error.SupportProfileStoreWriteFailed;
        }
        if (!file.commit()) return error.SupportProfileStoreWriteFailed;
    }
};
