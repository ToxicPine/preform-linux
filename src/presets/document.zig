//! Read preset settings without replacing references in the original document.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

pub const Document = struct {
    data: qt.QVariant,
    global: qt.QVariant,
    model: qt.QVariant,

    pub fn deinit(self: Document) void {
        self.data.delete();
        self.global.delete();
        self.model.delete();
    }
};

/// Paths use QFile syntax, including :/ resource paths. Relative references are
/// anchored to the containing preset file, never the process's current directory.
pub fn load(path: []const u8, diagnostic: qt.QVariant) !Document {
    const data = try readObject(path, diagnostic);
    defer data.delete();
    return resolve(data, path, diagnostic);
}

/// Resolve a document from a custom-preset store using that store's filename.
/// Native semantic/schema validation follows in the preset construction layer.
pub fn resolve(data: qt.QVariant, source_path: []const u8, diagnostic: qt.QVariant) !Document {
    if (data.typeId() != Type.QVariantMap) return error.ExpectedPresetObject;
    if (std.mem.indexOfScalar(u8, source_path, 0) != null) return error.InvalidPresetSettingsPath;
    var fields = data.toMap(allocator);
    defer {
        for (fields.keys()) |key| allocator.free(key);
        for (fields.values()) |value| value.delete();
        fields.deinit(allocator);
    }
    const global = try resolveSettings(fields.get("GlobalSettings") orelse return error.MissingPresetField, source_path, diagnostic);
    errdefer global.delete();
    const model = try resolveSettings(fields.get("ModelSettings") orelse return error.MissingPresetField, source_path, diagnostic);
    return .{ .data = qt.QVariant.new3(data), .global = global, .model = model };
}

fn resolveSettings(value: qt.QVariant, source_path: []const u8, diagnostic: qt.QVariant) !qt.QVariant {
    if (value.typeId() == Type.QVariantMap) return qt.QVariant.new3(value);
    if (value.typeId() != Type.QString) return error.InvalidPresetSettings;
    const reference = value.toString(allocator);
    defer allocator.free(reference);
    if (reference.len == 0 or std.mem.indexOfScalar(u8, reference, 0) != null)
        return error.InvalidPresetSettingsPath;
    if (qt.QDir.isAbsolutePath(reference)) return readObject(reference, diagnostic);
    if (source_path.len == 0) return error.MissingPresetSourcePath;
    const source = qt.QFileInfo.new2(source_path);
    defer source.delete();
    const directory = source.dir();
    defer directory.delete();
    const path = directory.absoluteFilePath(allocator, reference);
    defer allocator.free(path);
    return readObject(path, diagnostic);
}

fn readObject(path: []const u8, diagnostic: qt.QVariant) !qt.QVariant {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidPresetSettingsPath;
    const file = qt.QFile.new2(path);
    defer file.delete();
    if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly)) {
        const reason = file.errorString(allocator);
        defer allocator.free(reason);
        try message(diagnostic, "{s}: {s}", .{ path, reason });
        return error.PresetDocumentReadFailed;
    }
    const bytes = file.readAll(allocator);
    defer allocator.free(bytes);
    if (file.error0() != qt.qfiledevice_enums.FileError.NoError) {
        const reason = file.errorString(allocator);
        defer allocator.free(reason);
        try message(diagnostic, "{s}: {s}", .{ path, reason });
        return error.PresetDocumentReadFailed;
    }
    const failure = qt.QJsonParseError.new();
    defer failure.delete();
    const json = qt.QJsonDocument.fromJson2(bytes, failure);
    defer json.delete();
    if (json.isNull()) {
        const reason = failure.errorString(allocator);
        defer allocator.free(reason);
        try message(diagnostic, "{s}, byte {d}: {s}", .{ path, failure.offset(), reason });
        return error.InvalidPresetJson;
    }
    if (!json.isObject()) {
        try message(diagnostic, "{s}: expected a JSON object", .{path});
        return error.ExpectedPresetObject;
    }
    return json.toVariant();
}

fn message(diagnostic: qt.QVariant, comptime format: []const u8, values: anytype) !void {
    const text = try std.fmt.allocPrint(allocator, format, values);
    defer allocator.free(text);
    const value = qt.QVariant.new24(text);
    defer value.delete();
    diagnostic.swap(value);
}

fn writeFixture(directory: qt.QTemporaryDir, name: []const u8, bytes: []const u8) !void {
    const path = directory.filePath(std.testing.allocator, name);
    defer std.testing.allocator.free(path);
    const file = qt.QFile.new2(path);
    defer file.delete();
    try std.testing.expect(file.open(qt.qiodevicebase_enums.OpenModeFlag.WriteOnly));
    try std.testing.expectEqual(@as(i64, @intCast(bytes.len)), file.write3(bytes));
}

test "preset references resolve beside their document and preserve raw fields" {
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    try writeFixture(directory, "global settings.json", "{\"printer\":\"Form 4B\"}");
    try writeFixture(directory, "模型.json", "{\"scale\":2}");
    try writeFixture(directory, "preset.json", "{\"GlobalSettings\":\"global settings.json\",\"ModelSettings\":\"模型.json\",\"extension\":true}");
    const path = directory.filePath(std.testing.allocator, "preset.json");
    defer std.testing.allocator.free(path);
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const document = try load(path, diagnostic);
    defer document.deinit();
    var raw = document.data.toMap(std.testing.allocator);
    defer {
        for (raw.keys()) |key| std.testing.allocator.free(key);
        for (raw.values()) |value| value.delete();
        raw.deinit(std.testing.allocator);
    }
    try std.testing.expectEqual(Type.QString, raw.get("GlobalSettings").?.typeId());
    try std.testing.expect(raw.get("extension").?.toBool());
    try std.testing.expectEqual(Type.QVariantMap, document.global.typeId());
    try std.testing.expectEqual(Type.QVariantMap, document.model.typeId());
    // The resolved snapshot survives subsequent changes to the referenced file.
    try writeFixture(directory, "模型.json", "{\"scale\":3}");
    var model = document.model.toMap(std.testing.allocator);
    defer {
        for (model.keys()) |key| std.testing.allocator.free(key);
        for (model.values()) |value| value.delete();
        model.deinit(std.testing.allocator);
    }
    try std.testing.expectEqual(@as(i32, 2), model.get("scale").?.toInt());
}

test "invalid referenced files fail without replacing their source" {
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    const path = directory.filePath(std.testing.allocator, "preset.json");
    defer std.testing.allocator.free(path);
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    try std.testing.expectError(error.PresetDocumentReadFailed, load(path, diagnostic));
    try writeFixture(directory, "preset.json", "{\"GlobalSettings\":\"missing.json\",\"ModelSettings\":{}}");
    try std.testing.expectError(error.PresetDocumentReadFailed, load(path, diagnostic));
    try writeFixture(directory, "preset.json", "{\"GlobalSettings\":\"bad.json\",\"ModelSettings\":{}}");
    try writeFixture(directory, "bad.json", "{invalid");
    try std.testing.expectError(error.InvalidPresetJson, load(path, diagnostic));
    try writeFixture(directory, "bad.json", "[]");
    try std.testing.expectError(error.ExpectedPresetObject, load(path, diagnostic));
    const reason = diagnostic.toString(std.testing.allocator);
    defer std.testing.allocator.free(reason);
    try std.testing.expect(std.mem.indexOf(u8, reason, "bad.json") != null);
}

test "absolute references and inline settings need no containing filename" {
    const directory = qt.QTemporaryDir.new();
    defer directory.delete();
    try writeFixture(directory, "global.json", "{\"printer\":\"Form 4B\"}");
    const path = directory.filePath(std.testing.allocator, "global.json");
    defer std.testing.allocator.free(path);
    const bytes = try std.json.Stringify.valueAlloc(std.testing.allocator, .{ .GlobalSettings = path, .ModelSettings = .{ .scale = 1 } }, .{});
    defer std.testing.allocator.free(bytes);
    const json = qt.QJsonDocument.fromJson(bytes);
    defer json.delete();
    const data = json.toVariant();
    defer data.delete();
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const document = try resolve(data, "", diagnostic);
    defer document.deinit();
    try std.testing.expectEqual(Type.QVariantMap, document.global.typeId());
    try std.testing.expectEqual(Type.QVariantMap, document.model.typeId());
    const relative_json = qt.QJsonDocument.fromJson("{\"GlobalSettings\":\"global.json\",\"ModelSettings\":{}}");
    defer relative_json.delete();
    const relative = relative_json.toVariant();
    defer relative.delete();
    try std.testing.expectError(error.MissingPresetSourcePath, resolve(relative, "", diagnostic));
}
