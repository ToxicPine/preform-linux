//! Desktop preset catalog, immutable working snapshots, and atomic custom storage.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const presets = @import("preset.zig");
const documents = @import("document.zig");
const profiles = @import("../print_settings/resolver.zig");
const Store = @import("store.zig").Store;
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(Registry);
/// Registry invocations from Zig never publish their JS-owned wrappers to an
/// engine. Own that intermediate list until its consumer has copied the values.
pub const SnapshotList = struct {
    owner: qt.QObject,
    values: []qt.QVariant,
    pub fn init(source: qt.QObject, kind: enum { custom, default }) !SnapshotList {
        const result = try qml.invoke(source, switch (kind) {
            .custom => "getCustomPresets()",
            .default => "getDefaultPresets()",
        }, &.{});
        defer result.delete();
        if (!result.convert2(Type.QVariantList)) return error.ExpectedPresetList;
        const self: SnapshotList = .{ .owner = qt.QObject.new(), .values = result.toList(allocator) };
        errdefer self.deinit();
        for (self.values, 0..) |value, index| {
            if (!value.convert2(Type.QObjectStar)) return error.ExpectedPreset;
            const object = self.at(index);
            if (object.ptr == null) return error.ExpectedPreset;
            _ = try presets.state(object);
            object.setParent(self.owner);
        }
        return self;
    }
    pub fn at(self: SnapshotList, index: usize) qt.QObject {
        const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(self.values[index].constData().?))).*;
        return .{ .ptr = @ptrCast(pointer) };
    }
    pub fn variant(self: SnapshotList) qt.QVariant {
        return qt.QVariant.new20(self.values);
    }
    pub fn deinit(self: SnapshotList) void {
        for (self.values) |value| value.delete();
        allocator.free(self.values);
        self.owner.delete();
    }
};
const Method = enum(i32) {
    getDefaultPresets = 1,
    getCustomPresets,
    findCustomPreset,
    findDefaultPreset,
    isKnownPreset,
    isCustomPreset,
    isDefaultPreset,
    deleteCustomPreset,
    saveCustomPreset,
    makeCustomPreset,
    getWorkingPreset,
    setWorkingPreset,
    qml_getWorkingPresetId,
    segmentData,
};

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "PresetRegistry");
}

pub fn sourcePath(object: qt.QObject) ![]const u8 {
    if (!object.inherits(Registry.qt_class_name)) return error.ExpectedPresetRegistry;
    return Object.from(object).path;
}

pub fn isSplintTemplate(object: qt.QObject, id: qt.QVariant) !bool {
    if (!object.inherits(Registry.qt_class_name)) return error.ExpectedPresetRegistry;
    const self = Object.from(object);
    try self.ensureLoaded();
    const text = id.toString(allocator);
    defer allocator.free(text);
    const index = try find(self.defaults.items, text) orelse return false;
    return (try presets.state(self.defaults.items[index])).is_splint;
}

pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("Presets", "Registry", @ptrCast(object.ptr), null) < 0)
        return error.PresetRegistryRegistrationFailed;
    return object;
}

pub const Registry = struct {
    pub const qt_class_name = "PreForm::Presets::QmlPresetsRegistry";
    object: qt.QObject,
    path: []const u8,
    defaults: std.ArrayList(qt.QObject) = .empty,
    custom: std.ArrayList(qt.QObject) = .empty,
    working: ?qt.QObject = null,
    store: ?Store = null,
    store_error: ?anyerror = null,
    loaded: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("workingPresetChanged()");
        signal.delete();
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ switch (method) {
                .findCustomPreset, .findDefaultPreset, .isKnownPreset, .isCustomPreset, .isDefaultPreset, .deleteCustomPreset => "(QUuid)",
                .saveCustomPreset, .makeCustomPreset => "(QVariantMap)",
                .setWorkingPreset, .segmentData => "(" ++ presets.pointer_name ++ ")",
                else => "()",
            };
            const result = switch (method) {
                .getDefaultPresets, .getCustomPresets => presets.List.name,
                .findCustomPreset, .findDefaultPreset, .getWorkingPreset => presets.pointer_name,
                .isKnownPreset, .isCustomPreset, .isDefaultPreset, .deleteCustomPreset => "bool",
                .saveCustomPreset, .makeCustomPreset => presets.result_name,
                .setWorkingPreset => "void",
                .qml_getWorkingPresetId => "QUuid",
                .segmentData => "QVariantMap",
            };
            const item = builder.addMethod2(signature, result);
            if (method != .deleteCustomPreset and method != .saveCustomPreset and method != .setWorkingPreset)
                item.setConst();
            switch (method) {
                .findCustomPreset, .findDefaultPreset, .isKnownPreset, .isCustomPreset, .isDefaultPreset, .deleteCustomPreset => item.setParameterNames(allocator, &.{"id"}),
                .saveCustomPreset, .makeCustomPreset => item.setParameterNames(allocator, &.{"json"}),
                .setWorkingPreset => item.setParameterNames(allocator, &.{"qmlPreset"}),
                .segmentData => item.setParameterNames(allocator, &.{"preset"}),
                else => {},
            }
            item.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Registry {
        const self = try allocator.create(Registry);
        errdefer allocator.destroy(self);
        const base = qt.QStandardPaths.writableLocation(allocator, qt.qstandardpaths_enums.StandardLocation.AppDataLocation);
        defer allocator.free(base);
        const directory = qt.QDir.new4(base);
        defer directory.delete();
        self.* = .{ .object = object, .path = directory.filePath(allocator, "presets.json") };
        return self;
    }

    pub fn deinit(self: *Registry) void {
        if (self.store) |*store| store.deinit();
        // QObject owns the internal preset snapshots as children.
        self.defaults.deinit(allocator);
        self.custom.deinit(allocator);
        allocator.free(self.path);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Registry, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod or index == 0) return;
        const method: Method = @enumFromInt(index);
        if (method == .saveCustomPreset or method == .makeCustomPreset) {
            const result = try presets.CreationResult.create();
            errdefer result.object.delete();
            const data = qml.variant(Type.QVariantMap, args[1].?);
            defer data.delete();
            const value = self.make(data, method == .saveCustomPreset, result) catch |err| failure: {
                result.fail(err);
                break :failure null;
            };
            if (value) |preset| result.succeed(preset);
            returnObject(args, result.object);
            return;
        }
        try self.ensureLoaded();
        switch (method) {
            .getDefaultPresets, .getCustomPresets => try list(args, if (method == .getDefaultPresets) self.defaults.items else self.custom.items),
            .findCustomPreset, .findDefaultPreset, .isKnownPreset, .isCustomPreset, .isDefaultPreset, .deleteCustomPreset => {
                const uuid = qml.variant(Type.QUuid, args[1].?);
                defer uuid.delete();
                const id = uuid.toString(allocator);
                defer allocator.free(id);
                const custom_index = try find(self.custom.items, id);
                const default_index = try find(self.defaults.items, id);
                switch (method) {
                    .findCustomPreset, .findDefaultPreset => {
                        const selected = if (method == .findCustomPreset) custom_index else default_index;
                        const entries = if (method == .findCustomPreset) self.custom.items else self.defaults.items;
                        returnObject(args, if (selected) |i| try presets.copy(null, entries[i]) else null);
                    },
                    .isKnownPreset => boolean(args, custom_index != null or default_index != null),
                    .isCustomPreset => boolean(args, custom_index != null),
                    .isDefaultPreset => boolean(args, default_index != null),
                    .deleteCustomPreset => boolean(args, self.remove(id, custom_index) catch |err| failure: {
                        std.log.err("Cannot delete preset from {s}: {s}", .{ self.path, @errorName(err) });
                        break :failure false;
                    }),
                    else => unreachable,
                }
            },
            .getWorkingPreset => returnObject(args, if (self.working) |value| try presets.copy(null, value) else null),
            .setWorkingPreset => {
                const pointer = qml.arg(?*anyopaque, args, 1).*;
                const replacement = if (pointer) |value| try presets.copy(self.object, .{ .ptr = @ptrCast(value) }) else null;
                const previous = self.working;
                self.working = replacement;
                if (previous) |value| value.delete();
                var signal_args = [_]?*anyopaque{null};
                Object.emit(self.object, 0, &signal_args);
            },
            .qml_getWorkingPresetId => {
                const text = if (self.working) |value| try idOf(value) else try allocator.dupe(u8, "");
                defer allocator.free(text);
                const uuid = qt.QUuid.new6(text);
                defer uuid.delete();
                const value = qml.variant(Type.QUuid, @ptrCast(uuid.ptr));
                defer value.delete();
                assign(args, value);
            },
            .segmentData => {
                const pointer = qml.arg(?*anyopaque, args, 1).*;
                const value = try self.segment(if (pointer) |p| .{ .ptr = @ptrCast(p) } else null);
                defer value.delete();
                assign(args, value);
            },
            else => unreachable,
        }
    }

    fn ensureLoaded(self: *Registry) !void {
        if (self.loaded) return;
        errdefer {
            for (self.defaults.items) |value| value.delete();
            self.defaults.clearRetainingCapacity();
            for (self.custom.items) |value| value.delete();
            self.custom.clearRetainingCapacity();
            if (self.store) |*store| store.deinit();
            self.store = null;
        }
        try profiles.loadMaterials();
        const stems = [_][]const u8{ "orthodonticModels", "restorativeModels", "occlusalGuards", "surgicalGuides", "dentureBases", "dentureTeeth" };
        try self.defaults.ensureTotalCapacity(allocator, 26);
        for ([_][]const u8{ "F4B", "F4BL", "F3B", "F3BL", "F2" }) |family| {
            for (stems, 0..) |stem, i| {
                if (std.mem.eql(u8, family, "F2") and i >= 4) continue;
                if ((std.mem.eql(u8, family, "F3B") or std.mem.eql(u8, family, "F3BL")) and i == 4) continue;
                const path = try std.fmt.allocPrint(allocator, ":/preset_templates/{s}_{s}.json", .{ stem, family });
                defer allocator.free(path);
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const document = try documents.load(path, diagnostic);
                defer document.deinit();
                const value = try presets.createDocument(self.object, document, diagnostic);
                (try presets.state(value)).is_splint = i == 2;
                self.defaults.appendAssumeCapacity(value);
            }
        }
        self.store = Store.open(allocator, self.path) catch |err| unavailable: {
            self.store_error = err;
            std.log.err("Cannot load custom presets from {s}: {s}", .{ self.path, @errorName(err) });
            break :unavailable null;
        };
        if (self.store) |*store| {
            try self.custom.ensureTotalCapacity(allocator, store.records().len);
            for (store.records()) |record| {
                const bytes = try std.json.Stringify.valueAlloc(allocator, record, .{});
                defer allocator.free(bytes);
                const json = qt.QJsonDocument.fromJson(bytes);
                defer json.delete();
                const data = json.toVariant();
                defer data.delete();
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const value = self.construct(data, self.object, diagnostic) catch |err| {
                    const reason = diagnostic.toString(allocator);
                    defer allocator.free(reason);
                    std.log.err("Cannot resolve a custom preset in {s}: {s} {s}", .{ self.path, @errorName(err), reason });
                    continue;
                };
                self.custom.appendAssumeCapacity(value);
            }
        }
        self.loaded = true;
    }

    fn construct(self: *Registry, data: qt.QVariant, parent: qt.QObject, diagnostic: qt.QVariant) !qt.QObject {
        const document = try documents.resolve(data, self.path, diagnostic);
        defer document.deinit();
        return presets.createDocument(parent, document, diagnostic);
    }

    fn make(self: *Registry, data: qt.QVariant, save: bool, result: *presets.CreationResult) !qt.QObject {
        try self.ensureLoaded();
        const value = try self.construct(data, result.object, result.message);
        if (!save) return value;
        const stored = try presets.copy(self.object, value);
        errdefer stored.delete();
        const id = try idOf(value);
        defer allocator.free(id);
        const existing = try find(self.custom.items, id);
        if (existing == null) try self.custom.ensureUnusedCapacity(allocator, 1);
        const store = if (self.store) |*store| store else return self.store_error orelse error.PresetStoreUnavailable;
        const file = qt.QFileInfo.new2(self.path);
        defer file.delete();
        const directory = file.dir();
        defer directory.delete();
        if (!directory.mkpath(".")) return error.PresetStoreDirectoryCreationFailed;
        const encoded = qt.QJsonDocument.fromVariant(data);
        defer encoded.delete();
        const bytes = encoded.toJson(allocator);
        defer allocator.free(bytes);
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, bytes, .{ .parse_numbers = false });
        defer parsed.deinit();
        try store.upsert(parsed.value);
        if (existing) |i| {
            const previous = self.custom.items[i];
            self.custom.items[i] = stored;
            previous.delete();
        } else self.custom.appendAssumeCapacity(stored);
        return value;
    }

    fn remove(self: *Registry, id: []const u8, index: ?usize) !bool {
        const i = index orelse return false;
        const store = if (self.store) |*store| store else return self.store_error orelse error.PresetStoreUnavailable;
        if (!try store.remove(id)) return false;
        self.custom.orderedRemove(i).delete();
        return true;
    }

    fn segment(self: *Registry, object: ?qt.QObject) !qt.QVariant {
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        if (object) |value| {
            const state = try presets.state(value);
            fields = state.properties[6].toMap(allocator);
            const text = state.properties[1].toString(allocator);
            defer allocator.free(text);
            const template = try find(self.defaults.items, text);
            const name = if (template) |i| qt.QVariant.new3((try presets.state(self.defaults.items[i])).properties[2]) else qt.QVariant.new24("unknown");
            // Replace an extension field of the same name without leaking its key.
            if (fields.getPtr("templateName")) |previous| {
                previous.delete();
                previous.* = name;
            } else {
                errdefer name.delete();
                const key = try allocator.dupe(u8, "templateName");
                errdefer allocator.free(key);
                try fields.put(allocator, key, name);
            }
        }
        return qt.QVariant.new22(allocator, fields);
    }
};

fn idOf(object: qt.QObject) ![]const u8 {
    return (try presets.state(object)).properties[0].toString(allocator);
}

fn find(objects: []const qt.QObject, id: []const u8) !?usize {
    for (objects, 0..) |object, i| {
        const text = try idOf(object);
        defer allocator.free(text);
        if (std.mem.eql(u8, text, id)) return i;
    }
    return null;
}

fn list(args: qml.Args, entries: []const qt.QObject) !void {
    if (args[0] == null) return;
    var objects: std.ArrayList(qt.QObject) = .empty;
    defer objects.deinit(allocator);
    errdefer for (objects.items) |value| value.delete();
    try objects.ensureTotalCapacity(allocator, entries.len);
    const values = try allocator.alloc(qt.QVariant, entries.len);
    defer allocator.free(values);
    var count: usize = 0;
    defer for (values[0..count]) |value| value.delete();
    for (entries, 0..) |entry, i| {
        const object = try presets.copy(null, entry);
        objects.appendAssumeCapacity(object);
        qt.QQmlEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        var pointer: ?*anyopaque = @ptrCast(object.ptr);
        values[i] = qml.variant(Type.QObjectStar, @ptrCast(&pointer));
        count += 1;
    }
    const value = try presets.List.fromObjects(values);
    defer value.delete();
    assign(args, value);
}

fn boolean(args: qml.Args, value: bool) void {
    if (args[0] != null) qml.arg(bool, args, 0).* = value;
}

fn assign(args: qml.Args, value: qt.QVariant) void {
    if (args[0]) |destination| {
        qt.QMetaType.destruct(value.typeId(), destination);
        _ = qt.QMetaType.construct(value.typeId(), destination, value.constData());
    }
}

fn returnObject(args: qml.Args, object: ?qt.QObject) void {
    if (args[0] != null) {
        if (object) |value| qt.QQmlEngine.setObjectOwnership(value, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        qml.arg(?*anyopaque, args, 0).* = if (object) |value| @ptrCast(value.ptr) else null;
    } else if (object) |value| value.delete();
}
