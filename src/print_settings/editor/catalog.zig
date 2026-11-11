//! Native editor sources and stable profile snapshots shared by editor models.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
const tabs = @import("source_tab.zig");
const allocator = std.heap.c_allocator;
pub const OperationResult = struct { success: bool, message: qt.QVariant };
const Object = qml.Object(Catalog);
const Type = qt.qmetatype_enums.Type;
const Method = enum(i32) { registryChanged, sourceTabsChanged, profilesChanged, refreshSources, invalidateProfiles, registryDestroyed, profiles, addDirectory, syncDirectory, removeDirectory, directoryURL, exportProfile, storeProfile, eraseProfile };
const Field = enum(i32) { registry, sourceTabs };
const DirectoryAction = enum(c_int) { add, sync, remove };
pub const ProfileAction = enum { store, erase };
extern fn preform_editor_source_dirs(usize, qt.QObject, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_profiles(usize, qt.QObject, *anyopaque, c_int, ?*const anyopaque, qt.QObject, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_directory_action(usize, qt.QObject, c_int, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_export_profile(usize, qt.QObject, qt.QObject, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_profile_action(usize, qt.QObject, qt.QObject, ?*const anyopaque, bool, *anyopaque) callconv(.c) c_int;
extern fn preform_editor_erasure_replacement(usize, qt.QObject, *const anyopaque, qt.QObject, qt.QObject, *?*anyopaque) callconv(.c) c_int;
extern fn preform_editor_erase_all_profiles(usize, qt.QObject, c_int, ?*const anyopaque, *anyopaque) callconv(.c) c_int;
pub extern fn preform_editor_uuid_list_type() callconv(.c) c_int;

pub fn register() !void {
    try Object.register("LibPreForm.Native", "PrintSettingsCatalog");
}
pub fn create(parent: qt.QObject) !*Catalog {
    return Object.from(try Object.create(parent));
}
const Entry = struct { tab: qt.QVariant, values: qt.QVariant };
pub const Catalog = struct {
    object: qt.QObject,
    registry: ?qt.QObject = null,
    sources: qt.QVariant,
    cache: std.ArrayList(Entry) = .empty,
    connections: [5]?qt.QMetaObject__Connection = @splat(null),
    loading_materials: bool = false,
    invalidation_pending: bool = false,
    mutating: bool = false,
    sources_pending: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const item = switch (method) {
                .registryChanged, .sourceTabsChanged, .profilesChanged => builder.addSignal(@tagName(method) ++ "()"),
                .profiles => builder.addMethod2("profiles(QVariant)", "QVariantList"),
                .addDirectory => builder.addMethod2("addDirectory(QUrl)", "QString"),
                .syncDirectory, .removeDirectory => builder.addMethod2(@tagName(method) ++ "(QVariant)", "QString"),
                .directoryURL => builder.addMethod2("directoryURL(QVariant)", "QUrl"),
                .exportProfile => builder.addMethod2("exportProfile(QUrl,QObject*)", "QString"),
                .storeProfile, .eraseProfile => builder.addMethod2(@tagName(method) ++ "(QVariant,QObject*)", "QString"),
                else => builder.addSlot(@tagName(method) ++ "()"),
            };
            item.delete();
        }
        inline for (.{ .{ "registry", "QObject*", Method.registryChanged }, .{ "sourceTabs", "QVariantList", Method.sourceTabsChanged } }, 0..) |field, index| {
            const property = builder.addProperty32(field[0], field[1], @intFromEnum(field[2]));
            property.setReadable(true);
            property.setWritable(index == 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Catalog {
        const self = try allocator.create(Catalog);
        self.* = .{ .object = object, .sources = qt.QVariant.new20(&.{}) };
        return self;
    }
    pub fn deinit(self: *Catalog) void {
        self.disconnect();
        self.clear();
        self.cache.deinit(allocator);
        self.sources.delete();
        allocator.destroy(self);
    }
    fn disconnect(self: *Catalog) void {
        for (&self.connections) |*entry| {
            if (entry.*) |connection| {
                _ = qt.QObject.disconnect5(connection);
                connection.delete();
            }
            entry.* = null;
        }
    }
    fn emit(self: *Catalog, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }
    fn clear(self: *Catalog) void {
        for (self.cache.items) |entry| {
            // Published lists can remain in QML after a refresh. Their native
            // wrappers stay parent-owned until the catalog is destroyed.
            entry.values.delete();
            entry.tab.delete();
        }
        self.cache.clearRetainingCapacity();
    }
    fn refresh(self: *Catalog) !void {
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (values.items) |value| value.delete();
            values.deinit(allocator);
        }
        if (self.registry) |source| {
            const directories = qt.QVariant.new20(&.{});
            defer directories.delete();
            if (preform_editor_source_dirs((try native_context.library()).base, source, directories.data().?) != 1)
                return error.NativeEditorSourcesUnavailable;
            try values.append(allocator, try tabs.builtin(.custom));
            try values.append(allocator, try tabs.builtin(.formlabs));
            const dirs = directories.toList(allocator);
            defer allocator.free(dirs);
            defer for (dirs) |dir| dir.delete();
            for (dirs) |dir| {
                if (!std.mem.eql(u8, dir.typeName(), "QDir")) return error.NativeEditorDirectoryTypeMismatch;
                try values.append(allocator, try tabs.fromDirectory(.{ .ptr = @ptrCast(@constCast(dir.constData().?)) }));
            }
        }
        const next = qt.QVariant.new20(values.items);
        self.sources.delete();
        self.sources = next;
        self.clear();
        self.emit(.sourceTabsChanged);
        self.emit(.profilesChanged);
    }
    fn cached(self: *Catalog, tab: qt.QVariant) ?qt.QVariant {
        const meta = tab.metaType();
        defer meta.delete();
        for (self.cache.items) |entry| {
            if (tab.typeId() == entry.tab.typeId() and
                (!tab.isValid() or meta.equals(tab.constData(), entry.tab.constData()))) return qt.QVariant.new3(entry.values);
        }
        return null;
    }
    pub fn profiles(self: *Catalog, tab: qt.QVariant) !qt.QVariant {
        const source = self.registry orelse return error.EditorRegistryUnavailable;
        // An absent selection asks for all profiles. A default source-tab value
        // is different: it selects the Formlabs source, as the desktop does.
        const directory = if (tab.isValid()) try tabs.directory(tab) else qt.QVariant.new();
        defer directory.delete();
        if (self.cached(tab)) |value| return value;
        const kind = if (tab.isValid()) try qml.gadgetProperty(tab, "source") else qt.QVariant.new4(2);
        defer kind.delete();
        if (kind.toInt() != 1) {
            self.loading_materials = true;
            @import("../resolver.zig").loadMaterials() catch |failure| {
                self.loading_materials = false;
                return failure;
            };
            self.loading_materials = false;
        }
        if (self.invalidation_pending) {
            self.invalidation_pending = false;
            self.clear();
            self.emit(.profilesChanged);
            // A binding reacting to that signal may have filled the cache.
            if (self.cached(tab)) |value| return value;
        }
        const path = if (directory.isValid()) path: {
            const url = directory.toUrl();
            defer url.delete();
            const text = url.toLocalFile(allocator);
            defer allocator.free(text);
            break :path qt.QVariant.new24(text);
        } else null;
        defer if (path) |value| value.delete();
        const result = qt.QVariant.new20(&.{});
        errdefer result.delete();
        const context = try native_context.get();
        if (preform_editor_profiles(context.library.base, source, context.scene_manager, kind.toInt(), if (path) |value| value.constData() else null, self.object, result.data().?) < 0)
            return error.NativeEditorProfilesUnavailable;
        const entry = Entry{ .tab = qt.QVariant.new3(tab), .values = qt.QVariant.new3(result) };
        errdefer {
            entry.tab.delete();
            entry.values.delete();
        }
        try self.cache.append(allocator, entry);
        return result;
    }
    pub fn setRegistry(self: *Catalog, source: ?qt.QObject) !void {
        if (source) |value| if (!value.inherits("PreForm::PrintSettings::PrintSettingsRegistry")) return error.ExpectedPrintSettingsRegistry;
        if (if (self.registry) |old| if (source) |value| old.ptr == value.ptr else false else source == null) return;
        self.disconnect();
        self.registry = source;
        if (source) |value| {
            inline for (.{
                .{ "2configurableSourceDirsChanged()", "1refreshSources()" },
                .{ "2customPrintSettingsChanged()", "1invalidateProfiles()" },
                .{ "2materialBasedPrintSettingsChanged()", "1invalidateProfiles()" },
                .{ "2printSettingsInConfigurableSourceDirChanged(QString)", "1invalidateProfiles()" },
                .{ "2destroyed(QObject*)", "1registryDestroyed()" },
            }, 0..) |connection, index| self.connections[index] = qt.QObject.connect(value, connection[0], self.object, connection[1]);
        }
        try self.refresh();
        self.emit(.registryChanged);
    }
    fn localPath(url: qt.QUrl) !qt.QVariant {
        if (!url.isLocalFile()) return error.EditorDirectoryMustBeLocal;
        const text = url.toLocalFile(allocator);
        defer allocator.free(text);
        if (text.len == 0) return error.EditorDirectoryMustBeLocal;
        return qt.QVariant.new24(text);
    }
    fn sourcePath(tab: qt.QVariant) !?qt.QVariant {
        const directory = try tabs.directory(tab);
        defer directory.delete();
        if (!directory.isValid()) return null;
        const url = directory.toUrl();
        defer url.delete();
        return try localPath(url);
    }
    fn flush(self: *Catalog) !void {
        if (self.sources_pending) {
            self.sources_pending = false;
            self.invalidation_pending = false;
            try self.refresh();
        } else if (self.invalidation_pending) {
            self.invalidation_pending = false;
            self.clear();
            self.emit(.profilesChanged);
        }
    }
    pub fn changeDirectory(self: *Catalog, action: DirectoryAction, url: qt.QUrl) !qt.QVariant {
        return (try self.directoryResult(action, url)).message;
    }
    pub fn directoryResult(self: *Catalog, action: DirectoryAction, url: qt.QUrl) !OperationResult {
        const source = self.registry orelse return .{ .success = false, .message = qt.QVariant.new24("Not initialized") };
        if (self.mutating) return error.EditorRegistryMutationInProgress;
        const path = localPath(url) catch {
            const translated = qt.QCoreApplication.translate(allocator, "QObject", "Source directory must be a local folder.");
            defer allocator.free(translated);
            return .{ .success = false, .message = qt.QVariant.new24(translated) };
        };
        defer path.delete();
        const message = qt.QVariant.new24("");
        errdefer message.delete();
        const library = try native_context.library();
        self.mutating = true;
        const status = preform_editor_directory_action(library.base, source, @intFromEnum(action), path.constData().?, message.data().?);
        self.mutating = false;
        // The SDK can emit while its registry mutex is held. Read the new
        // directories only after that native call has returned and unlocked.
        try self.flush();
        if (status < 0) return error.NativeEditorDirectoryOperationFailed;
        return .{ .success = status == 1, .message = message };
    }
    /// The native result determines success independently of its diagnostic.
    /// Observers run after the registry mutation releases its native lock.
    pub fn mutateProfile(self: *Catalog, action: ProfileAction, input: qt.QVariant, profile: qt.QObject, message: qt.QVariant) !bool {
        const source = self.registry orelse return false;
        if (self.mutating) return error.EditorRegistryMutationInProgress;
        const tab = try tabs.fromVariant(input);
        defer tab.delete();
        const path = try sourcePath(tab);
        defer if (path) |value| value.delete();
        const library = try native_context.library();
        self.mutating = true;
        const status = preform_editor_profile_action(library.base, source, profile, if (path) |value| value.constData() else null, action == .erase, message.data().?);
        self.mutating = false;
        try self.flush();
        if (status < 0) return error.NativeEditorProfileMutationFailed;
        return status == 1;
    }
    /// Own the SDK's optional default value before erasing its custom source.
    /// A missing default is a valid null result; the caller owns any wrapper.
    pub fn erasureReplacement(self: *Catalog, pending: qt.QObject, removed: qt.QObject) !?qt.QObject {
        const source = self.registry orelse return null;
        const context = try native_context.get();
        var result: ?*anyopaque = null;
        if (preform_editor_erasure_replacement(context.library.base, source, context.scene_manager, pending, removed, &result) != 1)
            return error.NativeEditorReplacementUnavailable;
        return if (result) |pointer| .{ .ptr = @ptrCast(pointer) } else null;
    }
    pub fn eraseAllCustom(self: *Catalog, input: qt.QVariant, message: qt.QVariant) !bool {
        const source = self.registry orelse return false;
        if (self.mutating) return error.EditorRegistryMutationInProgress;
        const tab = try tabs.fromVariant(input);
        defer tab.delete();
        const kind = try qml.gadgetProperty(tab, "source");
        defer kind.delete();
        const path = try sourcePath(tab);
        defer if (path) |value| value.delete();
        const library = try native_context.library();
        self.mutating = true;
        const status = preform_editor_erase_all_profiles(library.base, source, kind.toInt(), if (path) |value| value.constData() else null, message.data().?);
        self.mutating = false;
        try self.flush();
        if (status < 0) return error.NativeEditorBulkEraseFailed;
        return status == 1;
    }
    pub fn exportProfile(_: *Catalog, url: qt.QUrl, profile: qt.QObject) !qt.QVariant {
        const context = try native_context.get();
        return exportToFile(.{ .ptr = @ptrCast(context.settings_api) }, url, profile);
    }
    pub fn dispatch(self: *Catalog, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .registry => qml.arg(?*anyopaque, args, 0).* = if (self.registry) |value| @ptrCast(value.ptr) else null,
                .sourceTabs => {
                    qt.QMetaType.destruct(Type.QVariantList, args[0].?);
                    _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, self.sources.constData());
                },
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const address = qml.arg(?*anyopaque, args, 0).*;
            try self.setRegistry(if (address) |value| .{ .ptr = @ptrCast(value) } else null);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (@as(Method, @enumFromInt(index))) {
            .registryChanged, .sourceTabsChanged, .profilesChanged => {},
            .refreshSources => if (self.mutating) {
                self.sources_pending = true;
            } else try self.refresh(),
            .invalidateProfiles => {
                if (self.loading_materials or self.mutating) {
                    self.invalidation_pending = true;
                } else {
                    self.clear();
                    self.emit(.profilesChanged);
                }
            },
            .registryDestroyed => try self.setRegistry(null),
            .profiles => {
                const value = try self.profiles(.{ .ptr = @ptrCast(args[1].?) });
                defer value.delete();
                qt.QMetaType.destruct(Type.QVariantList, args[0].?);
                _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, value.constData());
            },
            .storeProfile, .eraseProfile => |method| {
                const profile = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 2).* orelse return error.ExpectedNativePrintSetting) };
                const message = qt.QVariant.new24(if (self.registry == null) "Not initialized" else "");
                defer message.delete();
                _ = try self.mutateProfile(if (method == .storeProfile) .store else .erase, .{ .ptr = @ptrCast(args[1].?) }, profile, message);
                qt.QMetaType.destruct(Type.QString, args[0].?);
                _ = qt.QMetaType.construct(Type.QString, args[0].?, message.constData());
            },
            .addDirectory, .syncDirectory, .removeDirectory, .directoryURL, .exportProfile => {
                const location = if (methodIsURL(@enumFromInt(index)))
                    qml.variant(Type.QUrl, args[1].?)
                else
                    try tabs.directory(.{ .ptr = @ptrCast(args[1].?) });
                defer location.delete();
                if (!location.isValid()) return error.ExpectedDirectorySourceTab;
                const url = location.toUrl();
                defer url.delete();
                const value = switch (@as(Method, @enumFromInt(index))) {
                    .addDirectory => try self.changeDirectory(.add, url),
                    .syncDirectory => try self.changeDirectory(.sync, url),
                    .removeDirectory => try self.changeDirectory(.remove, url),
                    .directoryURL => qt.QVariant.new3(location),
                    .exportProfile => try self.exportProfile(url, .{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 2).*) }),
                    else => unreachable,
                };
                defer value.delete();
                const type_id = if (@as(Method, @enumFromInt(index)) == .directoryURL) Type.QUrl else Type.QString;
                qt.QMetaType.destruct(type_id, args[0].?);
                _ = qt.QMetaType.construct(type_id, args[0].?, value.constData());
            },
        };
    }
};

/// Use the controller's API input and the original QUrl::toLocalFile policy.
pub fn exportToFile(api: qt.QObject, url: qt.QUrl, profile: qt.QObject) !qt.QVariant {
    return (try exportResult(api, url, profile)).message;
}

pub fn exportResult(api: qt.QObject, url: qt.QUrl, profile: qt.QObject) !OperationResult {
    const text = url.toLocalFile(allocator);
    defer allocator.free(text);
    const path = qt.QVariant.new24(text);
    defer path.delete();
    const message = qt.QVariant.new24("");
    errdefer message.delete();
    const library = try native_context.library();
    const status = preform_editor_export_profile(library.base, api, profile, path.constData().?, message.data().?);
    if (status < 0) return error.NativeEditorExportFailed;
    return .{ .success = status == 1, .message = message };
}

fn methodIsURL(method: Method) bool {
    return method == .addDirectory or method == .exportProfile;
}
