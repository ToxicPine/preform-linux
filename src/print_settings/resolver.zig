//! Resolve material identifiers through the SDK's actual profile-selection policy.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const registry = @import("server_registry");
const json = @import("../native/json_validator.zig");
const qml = @import("../qt/object.zig");
const support = @import("../presets/support.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Resolver);
const Type = qt.qmetatype_enums.Type;

extern fn preform_resolve_print_setting(usize, *const anyopaque, *const anyopaque, *const anyopaque, ?[*:0]const u8, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_sorted_print_setting_ids(usize, *const anyopaque, *const anyopaque, *const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_machine_type_identifier(*const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_support_defaults(usize, ?*const anyopaque, usize, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_resolve_support_overrides(usize, ?*const anyopaque, usize, *const support.Overrides, *anyopaque, *anyopaque) callconv(.c) c_int;

extern fn preform_profile_support_knobs(usize, ?*const anyopaque, usize, usize, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_apply_support_knobs(usize, ?*const anyopaque, usize, *const support.Applied, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_clone_print_setting(usize, *const anyopaque, ?*const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_active_print_setting(usize, *const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_print_setting_machine_id(?*const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_copy_profile_for_import(usize, *const anyopaque, ?*const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_store_import_profile(usize, *anyopaque, ?*const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn storeImportedProfile(profile: ?*anyopaque, diagnostic: qt.QVariant) !bool {
    const configured = try native_context.get();
    const result = preform_store_import_profile(configured.library.base, configured.settings_registry, profile, diagnostic.data().?);
    if (result < 0) return error.NativeImportedProfileStorageFailed;
    return result == 1;
}

pub fn profileSupportKnobs(profile: ?*anyopaque, diagnostic: qt.QVariant) !?*anyopaque {
    const library = try native_context.library();
    var result: ?*anyopaque = null;
    if (preform_profile_support_knobs(library.base, profile, registry.objects.material_provider.size, registry.objects.support_provider.size, &result, diagnostic.data().?) < 0)
        return error.NativeSupportKnobOperationFailed;
    return result;
}

pub fn availableProfiles(machine: qt.QVariant) !qt.QVariant {
    const configured = try native_context.get();
    try loadMaterials();
    return @import("catalog.zig").load(configured.library, .{ .ptr = @ptrCast(configured.settings_registry) }, machine);
}

pub fn loadMaterials() !void {
    const object = try native_context.materialRegistry();
    const result = try qml.invoke(object, "qml_loadMaterials()", &.{});
    result.delete();
}

pub fn machineIdentifier(model: qt.QVariant, diagnostic: qt.QVariant) !qt.QVariant {
    const map_type = qt.QMetaType.new4(Type.QVariantMap);
    defer map_type.delete();
    const result = qt.QVariant.new2(map_type);
    errdefer result.delete();
    if (preform_machine_type_identifier(@ptrCast(model.ptr), result.data().?, diagnostic.data().?) < 0)
        return error.NativePresetMetadataFailed;
    return result;
}

pub fn findProfile(id: qt.QVariant) !qt.QObject {
    // JSON documents contain strings; the desktop's in-memory preset writer
    // carries a native QUuid until it serializes the document.
    if (id.typeId() != Type.QString and id.typeId() != Type.QUuid) return error.InvalidPrintSettingUuid;
    const text = id.toString(allocator);
    defer allocator.free(text);
    const uuid = qt.QUuid.new6(text);
    defer uuid.delete();
    if (uuid.isNull()) return error.InvalidPrintSettingUuid;
    const argument = qml.variant(Type.QUuid, @ptrCast(uuid.ptr));
    defer argument.delete();
    const configured = try native_context.get();
    const object = qt.QObject{ .ptr = @ptrCast(configured.settings_registry) };
    const value = try qml.invoke(object, "qml_findPrintSetting(QUuid)", &.{argument});
    defer value.delete();
    if (!std.mem.eql(u8, value.typeName(), "PreForm::PrintSettings::QmlPrintSetting*"))
        return error.NativePrintSettingReturnTypeMismatch;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.PresetPrintSettingUnavailable;
    return .{ .ptr = @ptrCast(pointer) };
}

/// Select through the SDK policy without modifying the active scene. The caller
/// owns the returned wrapper and the QString diagnostic.
pub fn resolveProfile(identifier: qt.QVariant, code: ?[]const u8, diagnostic: qt.QVariant) !?*anyopaque {
    if (identifier.typeId() != Type.QVariantMap) return error.ExpectedMaterialIdentifier;
    const configured = try native_context.get();
    var code_z: ?[:0]const u8 = null;
    defer if (code_z) |text| allocator.free(text);
    if (code) |text| {
        // The native constructor accepts a C string; never truncate a supplied
        // code into a different, potentially valid selection.
        if (std.mem.indexOfScalar(u8, text, 0) != null) {
            const message = qt.QVariant.new24("Print-setting codes cannot contain NUL characters");
            defer message.delete();
            diagnostic.swap(message);
            return null;
        }
        code_z = try allocator.dupeZ(u8, text);
    }
    var result: ?*anyopaque = null;
    const status = preform_resolve_print_setting(configured.library.base, configured.scene_manager, configured.settings_registry, identifier.constData().?, if (code_z) |text| text.ptr else null, &result, diagnostic.data().?);
    if (status < 0) return error.NativePrintSettingResolutionFailed;
    return result;
}

/// Native desktop ordering for one machine/material/thickness combination.
/// The returned metadata snapshot owns its values and never changes the scene.
pub fn sortedProfiles(identifier: qt.QVariant, diagnostic: qt.QVariant) !qt.QVariant {
    const ids = try sortedProfileIds(identifier, diagnostic);
    defer ids.delete();
    return @import("catalog.zig").snapshots(try native_context.printSettingRegistry(), ids, null);
}

/// Card construction consumes the ordered UUIDs without allocating unused maps.
pub fn sortedProfileIds(identifier: qt.QVariant, diagnostic: qt.QVariant) !qt.QVariant {
    if (identifier.typeId() != Type.QVariantMap) return error.ExpectedMaterialIdentifier;
    const configured = try native_context.get();
    try loadMaterials();
    const ids = qt.QVariant.new20(&.{});
    errdefer ids.delete();
    const status = preform_sorted_print_setting_ids(configured.library.base, configured.scene_manager, configured.settings_registry, identifier.constData().?, ids.data().?, diagnostic.data().?);
    if (status < 0) return error.NativePrintSettingCatalogFailed;
    return ids;
}

/// The scene getter returns an owning QmlPrintSetting wrapper, not a borrowed
/// project object. Callers release it after copying their dialog's selections.
pub fn activeProfile(diagnostic: qt.QVariant) !?*anyopaque {
    const configured = try native_context.get();
    var result: ?*anyopaque = null;
    if (preform_active_print_setting(configured.library.base, configured.scene_manager, &result, diagnostic.data().?) < 0)
        return error.NativeActivePrintSettingFailed;
    return result;
}

/// The caller owns the fresh wrapper. An invalid source returns null and fills
/// the caller-owned QString diagnostic; failures at the ABI boundary are errors.
pub fn cloneProfile(profile: ?*anyopaque, diagnostic: qt.QVariant) !?*anyopaque {
    const configured = try native_context.get();
    var result: ?*anyopaque = null;
    const status = preform_clone_print_setting(configured.library.base, configured.scene_manager, profile, &result, diagnostic.data().?);
    if (status < 0) return error.NativePrintSettingResolutionFailed;
    return result;
}

pub fn copyProfileForImport(profile: ?*anyopaque, diagnostic: qt.QVariant) !?*anyopaque {
    const configured = try native_context.get();
    var result: ?*anyopaque = null;
    if (preform_copy_profile_for_import(configured.library.base, configured.scene_manager, profile, &result, diagnostic.data().?) < 0)
        return error.NativePrintSettingImportCopyFailed;
    if (result) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return result;
}

fn profileData(pointer: ?*anyopaque) !*const anyopaque {
    const object = qt.QObject{ .ptr = @ptrCast(pointer orelse return error.ExpectedNativePrintSetting) };
    if (!object.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    // The pinned native QML wrapper's 40-byte PrintSetting follows QObject.
    return @ptrFromInt(@intFromPtr(pointer.?) + 16);
}

/// Borrowed from the profile's native value; never mutate, parent or delete it.
/// QML's baseMaterial getter instead allocates an independent provider copy.
pub fn borrowedBaseMaterial(profile: qt.QObject) !qt.QObject {
    const library = try native_context.library();
    const Get = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
    const address = library.pointer(Get, registry.lifecycle.print_setting_base_material)(try profileData(@ptrCast(profile.ptr)));
    return .{ .ptr = @ptrCast(@constCast(address)) };
}

pub fn compareImportVersion(incoming: ?*anyopaque, existing: ?*anyopaque) !i32 {
    const library = try native_context.library();
    const Compare = *const fn (*const anyopaque, *const anyopaque) callconv(.c) c_int;
    return library.pointer(Compare, registry.lifecycle.compare_import_version)(try profileData(incoming), try profileData(existing));
}

pub fn shouldCopyForImport(incoming: ?*anyopaque, existing: ?*anyopaque) !bool {
    const library = try native_context.library();
    const Compare = *const fn (*const anyopaque, *const anyopaque) callconv(.c) bool;
    return library.pointer(Compare, registry.lifecycle.should_copy_print_setting_for_import)(try profileData(incoming), try profileData(existing));
}

pub fn resolutionTakesFileVersion(resolution: i32, relation: i32) !bool {
    const library = try native_context.library();
    const TakesFile = *const fn (c_int, c_int) callconv(.c) bool;
    return library.pointer(TakesFile, registry.lifecycle.resolution_takes_file_version)(resolution, relation);
}

/// Keep the SDK's translated labels and version-dependent choices as a native
/// gadget. The desktop controller supplies the number of subsequent conflicts.
pub fn importConflictContent(profile: ?*anyopaque, source: qt.QUrl, remaining: i32) !qt.QVariant {
    if (remaining < 0) return error.InvalidRemainingConflictCount;
    _ = try profileData(profile);
    const configured = try native_context.get();
    const profile_type = qt.QMetaType.fromName("PreForm::PrintSettings::QmlPrintSetting*");
    defer profile_type.delete();
    if (!profile_type.isValid()) return error.NativePrintSettingTypeUnavailable;
    var pointer = profile;
    const incoming = qt.QVariant.new44(profile_type, @ptrCast(&pointer));
    defer incoming.delete();
    const url = qml.variant(Type.QUrl, @ptrCast(source.ptr));
    defer url.delete();
    const object = qt.QObject{ .ptr = @ptrCast(configured.settings_registry) };
    const result = try qml.invoke(object, "qml_makeImportConflictContent(PreForm::PrintSettings::QmlPrintSetting*,QUrl)", &.{ incoming, url });
    errdefer result.delete();
    const meta_type = result.metaType();
    defer meta_type.delete();
    const meta = meta_type.metaObject();
    if (meta.ptr == null) return error.NativeConflictContentUnavailable;
    const index = meta.indexOfProperty("remainingConflicts");
    if (index < 0) return error.NativeConflictContentUnavailable;
    const property = meta.property(index);
    defer property.delete();
    const count = qt.QVariant.new4(remaining);
    defer count.delete();
    if (!property.writeOnGadget(result.data(), count)) return error.NativeConflictCountWriteFailed;
    return result;
}

pub fn machineId(profile: ?*anyopaque, diagnostic: qt.QVariant) !qt.QVariant {
    _ = try native_context.library();
    const value = qt.QVariant.new24("");
    errdefer value.delete();
    if (preform_print_setting_machine_id(profile, value.data().?, diagnostic.data().?) < 0)
        return error.NativePresetMetadataFailed;
    return value;
}

pub fn resolveSupport(profile: ?*anyopaque, input: qt.QVariant, diagnostic: qt.QVariant) !qt.QVariant {
    const library = try native_context.library();
    const map_type = qt.QMetaType.new4(Type.QVariantMap);
    defer map_type.delete();
    const result = qt.QVariant.new2(map_type);
    errdefer result.delete();
    const validation = try json.validate(library, input, "SupportSettings");
    defer validation.delete();
    const message = validation.toString(allocator);
    defer allocator.free(message);
    if (message.len != 0) {
        diagnostic.swap(validation);
        return result;
    }
    const overrides = support.decode(input) catch |err| {
        const failure = qt.QVariant.new24(@errorName(err));
        defer failure.delete();
        diagnostic.swap(failure);
        return result;
    };
    if (preform_resolve_support_overrides(library.base, profile, registry.objects.material_provider.size, &overrides, result.data().?, diagnostic.data().?) < 0)
        return error.NativePresetMetadataFailed;
    return result;
}

pub fn applySupport(source: ?*anyopaque, resolved: qt.QVariant, bp2: bool, diagnostic: qt.QVariant) !?*anyopaque {
    const library = try native_context.library();
    const settings = support.applied(resolved, bp2) catch |err| {
        const failure = qt.QVariant.new24(@errorName(err));
        defer failure.delete();
        diagnostic.swap(failure);
        return null;
    };
    var result: ?*anyopaque = null;
    if (preform_apply_support_knobs(library.base, source, registry.objects.support_provider.size, &settings, &result, diagnostic.data().?) < 0)
        return error.NativeSupportKnobOperationFailed;
    return result;
}

pub const Resolver = struct {
    object: qt.QObject,
    message: []const u8,

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "PrintSettingResolver");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("errorChanged()");
        signal.delete();
        const property = builder.addProperty32("error", "QString", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
        inline for (.{ "resolve(QVariantMap,QString)", "resolve(QVariantMap)" }) |signature| {
            const method = builder.addMethod2(signature, "QObject*");
            method.delete();
        }
        const method = builder.addMethod2("machineIdentifier(QVariant)", "QVariantMap");
        method.delete();
        const defaults = builder.addMethod2("supportDefaults(QObject*)", "QVariantMap");
        defaults.delete();
        const overrides = builder.addMethod2("resolveSupportOverrides(QObject*,QVariantMap)", "QVariantMap");
        overrides.delete();
        const legacy = builder.addMethod2("applyLegacySupportOverrides(QVariantMap,QVariantMap)", "QVariantMap");
        legacy.delete();
        const knobs = builder.addMethod2("supportKnobs(QObject*)", "QObject*");
        knobs.delete();
        const apply = builder.addMethod2("applySupportOverrides(QObject*,QVariantMap,bool)", "QObject*");
        apply.delete();
        const clone = builder.addMethod2("cloneProfile(QObject*)", "QObject*");
        clone.delete();
        const machine = builder.addMethod2("machineId(QObject*)", "QString");
        machine.delete();
        inline for (.{ .{ "compareImportVersion(QObject*,QObject*)", "int" }, .{ "resolutionTakesFileVersion(int,int)", "bool" }, .{ "copyProfileForImport(QObject*)", "QObject*" }, .{ "shouldCopyForImport(QObject*,QObject*)", "bool" } }) |entry| {
            const import_method = builder.addMethod2(entry[0], entry[1]);
            import_method.delete();
        }
        const conflict = builder.addMethod2("importConflictContent(QObject*,QUrl,int)", "QVariant");
        conflict.delete();
        const catalog = builder.addMethod2("availableProfiles(QVariant)", "QVariantList");
        catalog.delete();
        const sorted = builder.addMethod2("sortedProfiles(QVariantMap)", "QVariantList");
        sorted.delete();
    }

    pub fn init(object: qt.QObject) !*Resolver {
        const self = try allocator.create(Resolver);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .message = try allocator.dupe(u8, "") };
        return self;
    }

    pub fn deinit(self: *Resolver) void {
        allocator.free(self.message);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Resolver, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = qt.QVariant.new24(self.message);
            defer value.delete();
            qt.QMetaType.destruct(Type.QString, args[0].?);
            _ = qt.QMetaType.construct(Type.QString, args[0].?, value.constData());
            return;
        }
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod or index == 0) return;
        if (index == 16 or index == 17) {
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariantList, destination);
                _ = qt.QMetaType.construct(Type.QVariantList, destination, null);
            }
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const input = if (index == 16)
                qt.QVariant{ .ptr = @ptrCast(args[1].?) }
            else
                qml.variant(Type.QVariantMap, args[1].?);
            defer if (index == 17) input.delete();
            const value = (if (index == 16) availableProfiles(input) else sortedProfiles(input, diagnostic)) catch |err| {
                self.setMessage(try allocator.dupe(u8, @errorName(err)));
                return;
            };
            defer value.delete();
            self.setMessage(diagnostic.toString(allocator));
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariantList, destination);
                _ = qt.QMetaType.construct(Type.QVariantList, destination, value.constData());
            }
            return;
        }
        if (index == 15) {
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariant, destination);
                _ = qt.QMetaType.construct(Type.QVariant, destination, null);
            }
            const value = importConflictContent(qml.arg(?*anyopaque, args, 1).*, .{ .ptr = @ptrCast(args[2].?) }, qml.arg(i32, args, 3).*) catch |err| {
                self.setMessage(try allocator.dupe(u8, @errorName(err)));
                return;
            };
            defer value.delete();
            self.setMessage(try allocator.dupe(u8, ""));
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariant, destination);
                _ = qt.QMetaType.construct(Type.QVariant, destination, @ptrCast(value.ptr));
            }
            return;
        }
        if (index == 14) {
            const differs = shouldCopyForImport(qml.arg(?*anyopaque, args, 1).*, qml.arg(?*anyopaque, args, 2).*) catch |err| {
                self.setMessage(try allocator.dupe(u8, @errorName(err)));
                if (args[0] != null) qml.arg(bool, args, 0).* = false;
                return;
            };
            self.setMessage(try allocator.dupe(u8, ""));
            if (args[0] != null) qml.arg(bool, args, 0).* = differs;
            return;
        }
        if (index == 11) {
            const relation = compareImportVersion(qml.arg(?*anyopaque, args, 1).*, qml.arg(?*anyopaque, args, 2).*) catch |err| {
                self.setMessage(try allocator.dupe(u8, @errorName(err)));
                if (args[0] != null) qml.arg(i32, args, 0).* = -1;
                return;
            };
            self.setMessage(try allocator.dupe(u8, ""));
            if (args[0] != null) qml.arg(i32, args, 0).* = relation;
            return;
        }
        if (index == 12) {
            const takes_file = try resolutionTakesFileVersion(qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*);
            if (args[0] != null) qml.arg(bool, args, 0).* = takes_file;
            return;
        }
        if (index == 13) {
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const result = try copyProfileForImport(qml.arg(?*anyopaque, args, 1).*, diagnostic);
            self.setMessage(diagnostic.toString(allocator));
            returnObject(args, result);
            return;
        }
        if (index == 10) {
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const value = try machineId(qml.arg(?*anyopaque, args, 1).*, diagnostic);
            defer value.delete();
            self.setMessage(diagnostic.toString(allocator));
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QString, destination);
                _ = qt.QMetaType.construct(Type.QString, destination, value.constData());
            }
            return;
        }
        if (index == 7 or index == 8 or index == 9) {
            returnObject(args, null);
            const configured = try native_context.get();
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            var result: ?*anyopaque = null;
            const status = if (index == 7) create: {
                break :create preform_profile_support_knobs(configured.library.base, qml.arg(?*anyopaque, args, 1).*, registry.objects.material_provider.size, registry.objects.support_provider.size, &result, diagnostic.data().?);
            } else if (index == 8) apply: {
                const input = qml.variant(Type.QVariantMap, args[2].?);
                defer input.delete();
                result = try applySupport(qml.arg(?*anyopaque, args, 1).*, input, qml.arg(bool, args, 3).*, diagnostic);
                break :apply @as(c_int, 1);
            } else clone: {
                result = try cloneProfile(qml.arg(?*anyopaque, args, 1).*, diagnostic);
                break :clone @as(c_int, 1);
            };
            self.setMessage(diagnostic.toString(allocator));
            if (status < 0) return error.NativeSupportKnobOperationFailed;
            returnObject(args, result);
            return;
        }
        if (index == 6) {
            const resolved = qml.variant(Type.QVariantMap, args[1].?);
            defer resolved.delete();
            const input = qml.variant(Type.QVariantMap, args[2].?);
            defer input.delete();
            const output = try support.applyLegacy(resolved, input);
            defer output.delete();
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariantMap, destination);
                _ = qt.QMetaType.construct(Type.QVariantMap, destination, output.constData());
            }
            return;
        }
        if (index >= 3 and index <= 5) {
            const configured = try native_context.get();
            const map_type = qt.QMetaType.new4(Type.QVariantMap);
            defer map_type.delete();
            const map = qt.QVariant.new2(map_type);
            defer map.delete();
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const status = if (index == 3)
                preform_machine_type_identifier(args[1].?, map.data().?, diagnostic.data().?)
            else if (index == 4)
                preform_support_defaults(configured.library.base, qml.arg(?*anyopaque, args, 1).*, registry.objects.material_provider.size, map.data().?, diagnostic.data().?)
            else resolve: {
                const input = qml.variant(Type.QVariantMap, args[2].?);
                defer input.delete();
                const resolved = try resolveSupport(qml.arg(?*anyopaque, args, 1).*, input, diagnostic);
                defer resolved.delete();
                map.swap(resolved);
                break :resolve @as(c_int, 1);
            };
            self.setMessage(diagnostic.toString(allocator));
            if (status < 0) return error.NativePresetMetadataFailed;
            if (args[0]) |destination| {
                qt.QMetaType.destruct(Type.QVariantMap, destination);
                _ = qt.QMetaType.construct(Type.QVariantMap, destination, map.constData());
            }
            return;
        }
        if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
        var code: ?[]const u8 = null;
        defer if (code) |text| allocator.free(text);
        if (index == 1) {
            const value = qml.variant(Type.QString, args[2].?);
            defer value.delete();
            code = value.toString(allocator);
        }
        const map = qml.variant(Type.QVariantMap, args[1].?);
        defer map.delete();
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const resolved = try resolveProfile(map, code, diagnostic);
        self.setMessage(diagnostic.toString(allocator));
        returnObject(args, resolved);
    }

    fn setMessage(self: *Resolver, message: []const u8) void {
        if (std.mem.eql(u8, self.message, message)) {
            allocator.free(message);
            return;
        }
        allocator.free(self.message);
        self.message = message;
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
};

fn returnObject(args: qml.Args, result: ?*anyopaque) void {
    if (args[0] != null) {
        qml.arg(?*anyopaque, args, 0).* = result;
    } else if (result) |object| {
        // A result discarded before QML wraps it still needs an owner.
        (qt.QObject{ .ptr = @ptrCast(object) }).delete();
    }
}
