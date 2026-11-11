//! Editor selection and value ownership, shared by the controller's operations.
//! The public controller and private diagnostic facade share one implementation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const abi = @import("../../qt/abi.zig");
const native_context = @import("../../native/context.zig");
const registry = @import("server_registry");
const profiles = @import("../resolver.zig");
const catalog = @import("catalog.zig");
const tabs = @import("source_tab.zig");
const imports = @import("import_cache.zig");
const conflicts = @import("conflicts.zig");
const algorithms = @import("algorithms.zig");
const allocator = std.heap.c_allocator;
const enum_name = "PreForm::PrintSettings::Editor::PrintSettingsEditorController::ImportConflictType";
var conflict_enum: i32 = 0;
pub const Object = qml.Object(Session);
const Type = qt.qmetatype_enums.Type;
const profile_type = "PreForm::PrintSettings::QmlPrintSetting*";
const algorithm_type = "PreForm::PrintSettings::QmlAlgorithmProfile*";
const Signal = enum(i32) {
    stateChanged,
    selectedPrintSettingChanged,
    selectedAlgorithmProfileChanged,
    selectedSourceTabChanged,
    printSettingToApplyOnExitChanged,
    sourceTabsChanged,
    customPrintSettingCountInTabChanged,
    printSettingsApiChanged,
    printSettingsRegistryChanged,
    knobsChanged,
};
const Method = enum(i32) {
    qml_editPublicFields = std.enums.values(Signal).len,
    qml_editPrivateFields,
    qml_editAlgorithmProfilePrivateFields,
    qml_selectSourceTab,
    qml_openSourceTab,
    syncSourceTab,
    removeSourceTab,
    removeConfigurableSourceDir,
    qml_addConfigurableSourceDir,
    exportPrintSetting,
    exportPrintSettingClearingPublicFields,
    qml_cancelEditing,
    qml_applyPrintSettingOnExit,
    savePrintSetting,
    saveAlgorithmProfile,
    eraseAlgorithmProfile,
    erasePrintSetting,
    eraseCustomPrintSettings,
    qml_clearImportCache,
    qml_getImportErrorMessage,
    qml_getImportKnobWarnings,
    importPrintSetting,
    importAsCopy,
    qml_doesPrintSettingConflict,
    qml_getImportConflictType,
    qml_getImportConflictContent,
    inputDestroyed,
    sourcesChanged,
    profilesChanged,
};
const PublicMethod = enum(i32) {
    qml_editPublicFields = std.enums.values(Signal).len,
    qml_editPrivateFields,
    qml_editAlgorithmProfilePrivateFields,
    qml_erasePrintSetting,
    qml_eraseCustomPrintSettings,
    qml_savePrintSetting,
    qml_saveAlgorithmProfile,
    qml_eraseAlgorithmProfile,
    qml_selectSourceTab,
    qml_openSourceTab,
    qml_syncSourceTab,
    qml_removeSourceTab,
    qml_exportPrintSetting,
    qml_exportPrintSettingClearingPublicFields,
    qml_importPrintSetting,
    qml_getImportErrorMessage,
    qml_getImportKnobWarnings,
    qml_doesPrintSettingConflict,
    qml_getImportConflictType,
    qml_getImportConflictContent,
    qml_importAsCopy,
    qml_clearImportCache,
    qml_cancelEditing,
    qml_applyPrintSettingOnExit,
    qml_addConfigurableSourceDir,
    qml_removeConfigurableSourceDir,

    fn operation(self: PublicMethod) Method {
        return switch (self) {
            .qml_erasePrintSetting => .erasePrintSetting,
            .qml_eraseCustomPrintSettings => .eraseCustomPrintSettings,
            .qml_savePrintSetting => .savePrintSetting,
            .qml_saveAlgorithmProfile => .saveAlgorithmProfile,
            .qml_eraseAlgorithmProfile => .eraseAlgorithmProfile,
            .qml_syncSourceTab => .syncSourceTab,
            .qml_removeSourceTab => .removeSourceTab,
            .qml_exportPrintSetting => .exportPrintSetting,
            .qml_exportPrintSettingClearingPublicFields => .exportPrintSettingClearingPublicFields,
            .qml_importPrintSetting => .importPrintSetting,
            .qml_importAsCopy => .importAsCopy,
            .qml_removeConfigurableSourceDir => .removeConfigurableSourceDir,
            inline else => |value| @field(Method, @tagName(value)),
        };
    }
};
const callbacks = .{ Method.inputDestroyed, Method.sourcesChanged, Method.profilesChanged };

fn arguments(comptime method: Method) [:0]const u8 {
    return switch (method) {
        .qml_editPublicFields, .qml_editPrivateFields, .qml_applyPrintSettingOnExit, .savePrintSetting, .erasePrintSetting => "(" ++ profile_type ++ ")",
        .qml_editAlgorithmProfilePrivateFields, .saveAlgorithmProfile, .eraseAlgorithmProfile => "(" ++ profile_type ++ "," ++ algorithm_type ++ ")",
        .qml_selectSourceTab, .qml_openSourceTab, .syncSourceTab, .removeSourceTab => "(QVariant)",
        .removeConfigurableSourceDir => "(PreForm::PrintSettings::Editor::PrintSettingsSourceTab*)",
        .qml_addConfigurableSourceDir => "(QUrl)",
        .exportPrintSetting, .exportPrintSettingClearingPublicFields => "(QUrl," ++ profile_type ++ ")",
        .eraseCustomPrintSettings => "(QList<QUuid>)",
        .qml_getImportErrorMessage, .qml_getImportKnobWarnings, .importPrintSetting, .importAsCopy, .qml_doesPrintSettingConflict, .qml_getImportConflictType, .qml_getImportConflictContent => "(QUrl)",
        .inputDestroyed => "(QObject*)",
        else => "()",
    };
}

fn publicReturn(method: Method) [:0]const u8 {
    return switch (method) {
        .qml_getImportErrorMessage, .qml_addConfigurableSourceDir => "QString",
        .qml_getImportKnobWarnings => "QStringList",
        .qml_doesPrintSettingConflict => "bool",
        .qml_getImportConflictType => "ImportConflictType",
        .qml_getImportConflictContent => conflicts.content_type,
        else => "void",
    };
}

fn report(operation: []const u8, code: []const u8) void {
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    std.json.Stringify.value(.{ .event = "editor_operation_failed", .operation = operation, .code = code }, .{}, &writer) catch return;
    writer.writeByte('\n') catch return;
    var bytes = writer.buffered();
    while (bytes.len != 0) {
        const count = std.c.write(2, bytes.ptr, bytes.len);
        if (count <= 0) return;
        bytes = bytes[@intCast(count)..];
    }
}
const Field = enum(i32) {
    printSettingsApi,
    printSettingsRegistry,
    knobs,
    selectedSourceTab,
    selectedPrintSetting,
    selectedAlgorithmProfile,
    printSettingToApplyOnExit,
    sourceTabs,
    customPrintSettingCountInTab,
    isSelecting,
    isEditing,
    isEditingPrintSetting,
    isEditingPublicFields,
    isEditingPrivateFields,
    isEditingAlgorithmProfile,
    isEditingAlgorithmProfilePublicFields,
    isEditingAlgorithmProfilePrivateFields,
};
const fields = .{
    .{ "PreForm::PrintSettings::I_PrintSettingsApi*", Signal.printSettingsApiChanged },
    .{ "PreForm::PrintSettings::PrintSettingsRegistry*", Signal.printSettingsRegistryChanged },
    .{ "const knobs::MaterialProvider*", Signal.knobsChanged },
    .{ "QVariant", Signal.selectedSourceTabChanged },
    .{ profile_type, Signal.selectedPrintSettingChanged },
    .{ "PreForm::PrintSettings::QmlAlgorithmProfile*", Signal.selectedAlgorithmProfileChanged },
    .{ profile_type, Signal.printSettingToApplyOnExitChanged },
    .{ "QVariantList", Signal.sourceTabsChanged },
    .{ "int", Signal.customPrintSettingCountInTabChanged },
} ++ .{.{ "bool", Signal.stateChanged }} ** 8;
const Input = enum { api, profile, algorithm };
const Weak = struct {
    value: ?qt.QObject = null,
    connection: ?qt.QMetaObject__Connection = null,
    fn clear(self: *Weak) void {
        disconnect(&self.connection);
        self.value = null;
    }
};
fn disconnect(connection: *?qt.QMetaObject__Connection) void {
    if (connection.*) |value| {
        _ = qt.QObject.disconnect5(value);
        value.delete();
    }
    connection.* = null;
}

pub fn register() !void {
    // Resolve the SDK types before Qt caches this class's properties. Linux
    // exports only the mutable pointer descriptor. Preserve the desktop's
    // distinct const pointer type while sharing the native QObject metadata.
    const library = try native_context.library();
    inline for (.{ registry.objects.material_provider.meta_type, registry.objects.material_provider.pointer_meta_type }) |offset| {
        if (abi.preform_register_meta_type(library.pointer(*const anyopaque, offset)) <= 0)
            return error.NativeMaterialProviderTypeUnavailable;
    }
    const pointer = qt.QMetaType.fromName("knobs::MaterialProvider*");
    defer pointer.delete();
    const const_pointer = qt.QMetaType.fromName("const knobs::MaterialProvider*");
    defer const_pointer.delete();
    if (!const_pointer.isValid()) {
        const meta = pointer.metaObject();
        if (meta.ptr == null or abi.preform_register_const_pointer_type(@ptrCast(meta.ptr)) <= 0)
            return error.NativeConstMaterialProviderTypeUnavailable;
    }
    if (catalog.preform_editor_uuid_list_type() <= 0) return error.EditorUuidListTypeUnavailable;
    const content_meta = try conflicts.contentMeta();
    defer content_meta.delete();
    try Object.register("LibPreForm.Native", "PrintSettingsEditorSession");
    conflict_enum = abi.preform_register_enum_type(enum_name, true);
    if (conflict_enum <= 0) return error.EditorConflictEnumRegistrationFailed;
    const enumeration = qt.QMetaType.new4(conflict_enum);
    defer enumeration.delete();
    qt.QMetaType.registerNormalizedTypedef("ImportConflictType", enumeration);
    try qml.Object(Controller).register("LibPreForm.Native", "PrintSettingsEditorController");
    try qml.Object(Controller).alias("PrintSettings.Editor", "PrintSettingsEditorController");
}

pub const Session = Implementation(false);
pub const Controller = Implementation(true);

fn Implementation(comptime public_contract: bool) type {
    return struct {
        const Self = @This();
        const QtObject = qml.Object(Self);
        pub const qt_class_name = if (public_contract) "PreForm::PrintSettings::Editor::PrintSettingsEditorController" else "PrintSettingsEditorSession";
        pub fn metaObjectReady(meta: qt.QMetaObject) !void {
            if (public_contract and !abi.preform_set_enum_owner(conflict_enum, @ptrCast(meta.ptr))) return error.EditorEnumOwnerRegistrationFailed;
        }

        pub const State = enum { selecting, public_fields, private_fields, algorithm_private_fields };
        object: qt.QObject,
        source: *catalog.Catalog,
        selected: qt.QVariant,
        inputs: [std.enums.values(Input).len]Weak = @splat(.{}),
        state: State = .selecting,
        knobs: ?qt.QVariant = null,
        pending: ?qt.QObject = null,
        import_cache: imports.Cache = .{},
        connections: [2]?qt.QMetaObject__Connection = @splat(null),

        pub fn describe(builder: qt.QMetaObjectBuilder) void {
            const enumeration = builder.addEnumerator("ImportConflictType");
            defer enumeration.delete();
            inline for (std.enums.values(conflicts.Kind)) |kind| _ = enumeration.addKey(@tagName(kind), @intFromEnum(kind));
            inline for (std.enums.values(Signal)) |signal| {
                const method = builder.addSignal(@tagName(signal) ++ "()");
                method.delete();
            }
            if (public_contract) {
                const enum_meta = qt.QMetaType.new4(conflict_enum);
                defer enum_meta.delete();
                enumeration.setMetaType(enum_meta);
                inline for (std.enums.values(PublicMethod)) |method| {
                    const op = comptime method.operation();
                    const item = builder.addMethod2(comptime @tagName(method) ++ arguments(op), publicReturn(op));
                    switch (op) {
                        .exportPrintSetting, .exportPrintSettingClearingPublicFields, .qml_getImportErrorMessage, .qml_getImportKnobWarnings, .qml_doesPrintSettingConflict, .qml_getImportConflictType, .qml_getImportConflictContent, .qml_clearImportCache => item.setConst(),
                        else => {},
                    }
                    item.delete();
                }
                inline for (callbacks) |method| {
                    const item = builder.addSlot(comptime @tagName(method) ++ arguments(method));
                    item.setAccess(qt.qmetaobject_enums.Access.Private);
                    item.delete();
                }
            } else {
                inline for (std.enums.values(Method)) |method| {
                    const signature = comptime @tagName(method) ++ arguments(method);
                    const item = switch (method) {
                        .savePrintSetting, .erasePrintSetting, .saveAlgorithmProfile, .eraseAlgorithmProfile, .qml_getImportErrorMessage, .importPrintSetting, .importAsCopy => builder.addMethod2(signature, "QString"),
                        .eraseCustomPrintSettings, .qml_getImportKnobWarnings => builder.addMethod2(signature, "QStringList"),
                        .qml_doesPrintSettingConflict => builder.addMethod2(signature, "bool"),
                        .qml_getImportConflictType => builder.addMethod2(signature, "int"),
                        .qml_getImportConflictContent => builder.addMethod2(signature, conflicts.content_type),
                        .syncSourceTab, .removeSourceTab, .removeConfigurableSourceDir, .qml_addConfigurableSourceDir, .exportPrintSetting, .exportPrintSettingClearingPublicFields => builder.addMethod2(signature, "QString"),
                        else => builder.addSlot(signature),
                    };
                    if (@intFromEnum(method) >= @intFromEnum(Method.inputDestroyed)) item.setAccess(qt.qmetaobject_enums.Access.Private);
                    item.delete();
                }
            }
            inline for (std.enums.values(Field), fields) |field, spec| {
                const meta = qt.QMetaType.fromName(spec[0]);
                defer meta.delete();
                const property = builder.addProperty4(@tagName(field), spec[0], meta, @intFromEnum(spec[1]));
                property.setReadable(true);
                property.setWritable(@intFromEnum(field) < 3);
                if (public_contract) {
                    property.setDesignable(true);
                    property.setStored(true);
                    property.setStdCppSet(@intFromEnum(field) < 3);
                    property.setEnumOrFlag(@intFromEnum(field) < 8);
                }
                property.delete();
            }
        }
        pub fn init(object: qt.QObject) !*Self {
            const self = try allocator.create(Self);
            errdefer allocator.destroy(self);
            const selected = try tabs.builtin(.custom);
            errdefer selected.delete();
            self.* = .{ .object = object, .selected = selected, .source = try catalog.create(object) };
            return self;
        }
        pub fn ready(self: *Self) !void {
            self.connections = .{
                qt.QObject.connect(self.source.object, "2sourceTabsChanged()", self.object, "1sourcesChanged()"),
                qt.QObject.connect(self.source.object, "2profilesChanged()", self.object, "1profilesChanged()"),
            };
        }
        pub fn deinit(self: *Self) void {
            for (&self.connections) |*connection| disconnect(connection);
            for (&self.inputs) |*entry| entry.clear();
            self.import_cache.clear();
            self.selected.delete();
            if (self.knobs) |value| value.delete();
            if (self.pending) |value| value.delete();
            self.source.object.delete();
            allocator.destroy(self);
        }
        fn emit(self: *Self, signal: Signal) void {
            var args = [_]?*anyopaque{null};
            QtObject.emit(self.object, @intFromEnum(signal), &args);
        }
        fn input(self: *Self, name: Input) ?qt.QObject {
            return self.inputs[@intFromEnum(name)].value;
        }
        fn setInput(self: *Self, name: Input, value: ?qt.QObject) bool {
            const entry = &self.inputs[@intFromEnum(name)];
            if ((if (entry.value) |old| old.ptr else null) == (if (value) |next| next.ptr else null)) return false;
            entry.clear();
            entry.value = value;
            if (value) |object| entry.connection = qt.QObject.connect(object, "2destroyed(QObject*)", self.object, "1inputDestroyed(QObject*)");
            return true;
        }
        fn setState(self: *Self, state: State) void {
            if (self.state == state) return;
            self.state = state;
            self.emit(.stateChanged);
        }
        pub fn editPublicFields(self: *Self, value: ?qt.QObject) !void {
            const profile = value orelse return;
            if (!profile.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
            // The original borrows this wrapper. QML edits its copy, while the
            // registry retains the saved value. Cancel does not undo wrapper edits.
            if (self.setInput(.profile, profile)) self.emit(.selectedPrintSettingChanged);
            self.setState(.public_fields);
        }
        pub fn cancelEditing(self: *Self) void {
            // Preserve upstream ordering: state first, then the weak selections.
            self.setState(.selecting);
            self.clearSelection();
        }
        fn clearSelection(self: *Self) void {
            if (self.setInput(.profile, null)) self.emit(.selectedPrintSettingChanged);
            if (self.setInput(.algorithm, null)) self.emit(.selectedAlgorithmProfileChanged);
        }
        pub fn selectSourceTab(self: *Self, value: qt.QVariant) !void {
            const next = try tabs.fromVariant(value);
            const meta = next.metaType();
            defer meta.delete();
            if (meta.equals(self.selected.constData(), next.constData())) {
                next.delete();
                return;
            }
            self.selected.delete();
            self.selected = next;
            self.emit(.selectedSourceTabChanged);
            self.emit(.customPrintSettingCountInTabChanged);
        }
        pub fn applyOnExit(self: *Self, profile: ?qt.QObject) !void {
            if (profile) |source| {
                if (!source.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
                if (self.pending) |old| {
                    const pointer = typedPointer(profile_type, source);
                    defer pointer.delete();
                    const same = try qml.invoke(old, "qml_equalTo(PreForm::PrintSettings::QmlPrintSetting*)", &.{pointer});
                    defer same.delete();
                    if (same.toBool()) return;
                }
            } else if (self.pending == null) return;
            const next: ?qt.QObject = if (profile) |source| clone: {
                const message = qt.QVariant.new24("");
                defer message.delete();
                const address = try profiles.cloneProfile(@ptrCast(source.ptr), message) orelse return error.NativeEditorSnapshotFailed;
                const copy = qt.QObject{ .ptr = @ptrCast(address) };
                copy.setParent(self.object);
                break :clone copy;
            } else null;
            const previous = self.pending;
            self.pending = next;
            if (previous) |old| old.delete();
            self.emit(.printSettingToApplyOnExitChanged);
        }
        /// Controller save semantics, with the SDK diagnostic returned to its UI
        /// boundary. A successful save ends editing without clearing weak inputs.
        pub fn savePrintSetting(self: *Self, value: ?qt.QObject) !qt.QVariant {
            const message = qt.QVariant.new24("");
            errdefer message.delete();
            if (value == null or self.source.registry == null or self.input(.api) == null) {
                self.setState(.selecting);
                return message;
            }
            // Native signals can reenter QML. Retain the incoming value before
            // touching the registry, just as the original controller does.
            const address = try profiles.cloneProfile(@ptrCast(value.?.ptr), message) orelse return error.NativeEditorSnapshotFailed;
            const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
            defer snapshot.delete();
            if (!try self.source.mutateProfile(.store, self.selected, snapshot, message)) {
                failure(.savePrintSetting);
                return message;
            }
            const pointer = typedPointer(profile_type, snapshot);
            defer pointer.delete();
            const logged = try qml.invoke(self.input(.api) orelse return error.NativeEditorApiUnavailable, "qml_logPrintSettingToSLog(PreForm::PrintSettings::QmlPrintSetting*)", &.{pointer});
            logged.delete();
            if (self.pending) |pending| if (try sameId(pending, snapshot)) try self.applyOnExit(snapshot);
            const source = try qml.gadgetProperty(self.selected, "source");
            defer source.delete();
            if (source.toInt() == @intFromEnum(tabs.Source.formlabs)) {
                const custom = try tabs.builtin(.custom);
                defer custom.delete();
                try self.selectSourceTab(custom);
            }
            self.setState(.selecting);
            return message;
        }
        pub fn erasePrintSetting(self: *Self, value: ?qt.QObject) !qt.QVariant {
            const message = qt.QVariant.new24("");
            errdefer message.delete();
            if (value == null or self.source.registry == null) return message;
            const address = try profiles.cloneProfile(@ptrCast(value.?.ptr), message) orelse return error.NativeEditorSnapshotFailed;
            const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
            defer snapshot.delete();
            const replacement = if (self.pending) |pending|
                if (try sameId(pending, snapshot)) try self.source.erasureReplacement(pending, snapshot) else null
            else
                null;
            defer if (replacement) |profile| profile.delete();
            if (!try self.source.mutateProfile(.erase, self.selected, snapshot, message)) {
                failure(.erasePrintSetting);
                return message;
            }
            // Upstream retains the pending value when no default was found. Erase
            // clears weak selections but does not change the current edit state.
            if (replacement) |profile| try self.applyOnExit(profile);
            self.clearSelection();
            return message;
        }
        pub fn eraseCustomPrintSettings(self: *Self, ids: []const qt.QVariant) !qt.QVariant {
            if (self.source.registry == null or ids.len == 0) return qt.QVariant.new25(allocator, &.{});
            for (ids) |id| if (id.typeId() != Type.QUuid) return error.ExpectedEditorUuid;
            const values = try self.source.profiles(self.selected);
            defer values.delete();
            const rows = values.toList(allocator);
            defer allocator.free(rows);
            defer for (rows) |row| row.delete();
            var selected: std.ArrayList(qt.QObject) = .empty;
            defer selected.deinit(allocator);
            var custom_count: usize = 0;
            for (rows) |row| {
                const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(row.constData().?))).* orelse return error.ExpectedNativePrintSetting;
                const profile = qt.QObject{ .ptr = @ptrCast(address) };
                const source = profile.property("source");
                defer source.delete();
                if (source.toInt() != @intFromEnum(tabs.Source.custom)) continue;
                custom_count += 1;
                const id = profile.property("id");
                defer id.delete();
                if (try containsId(ids, id)) try selected.append(allocator, profile);
            }
            // Iterating source rows, rather than requested IDs, both deduplicates
            // the request and excludes foreign, unknown and read-only profiles.
            if (selected.items.len == 0) return qt.QVariant.new25(allocator, &.{});
            const replacement: ?qt.QObject = if (self.pending) |pending| candidate: {
                for (selected.items) |profile| if (try sameId(pending, profile))
                    break :candidate try self.source.erasureReplacement(pending, pending);
                break :candidate null;
            } else null;
            defer if (replacement) |profile| profile.delete();
            var errors: std.ArrayList([]const u8) = .empty;
            defer {
                for (errors.items) |message| allocator.free(message);
                errors.deinit(allocator);
            }
            if (selected.items.len == custom_count) {
                const message = qt.QVariant.new24("");
                defer message.delete();
                const success = try self.source.eraseAllCustom(self.selected, message);
                if (!success) {
                    failure(.eraseCustomPrintSettings);
                    try appendMessage(&errors, message);
                }
                if (success) if (replacement) |profile| try self.applyOnExit(profile);
            } else {
                // The original attempts every ID, logs individual failures, then
                // commits the precomputed pending value even after partial failure.
                for (selected.items) |profile| {
                    const message = qt.QVariant.new24("");
                    defer message.delete();
                    if (!try self.source.mutateProfile(.erase, self.selected, profile, message)) {
                        failure(.eraseCustomPrintSettings);
                        try appendMessage(&errors, message);
                    }
                }
                if (replacement) |profile| try self.applyOnExit(profile);
            }
            // Both bulk paths clear selections on expected native errors, unlike
            // single-profile erasure. Neither resets the current edit state.
            self.clearSelection();
            return qt.QVariant.new25(allocator, errors.items);
        }
        fn mutateAlgorithm(self: *Self, action: algorithms.Action, value: ?qt.QObject, algorithm: ?qt.QObject) !qt.QVariant {
            const message = qt.QVariant.new24("");
            errdefer message.delete();
            if (value == null or algorithm == null or self.source.registry == null or self.input(.api) == null) {
                // The original save exits editing even on a missing input. Erase
                // leaves the editor state and both weak selections untouched.
                if (action == .save) self.setState(.selecting);
                return message;
            }
            const snapshot = try algorithms.prepare(value.?, algorithm.?, action) orelse return message;
            defer snapshot.delete();
            if (!try self.source.mutateProfile(.store, self.selected, snapshot, message)) {
                failure(if (action == .save) .saveAlgorithmProfile else .eraseAlgorithmProfile);
                return message;
            }
            try algorithms.copy(value.?, snapshot);
            if (action == .save) {
                if (self.pending) |pending| if (try sameId(pending, snapshot)) try self.applyOnExit(snapshot);
                self.setState(.selecting);
            }
            // Erasure deliberately does not update the original pending snapshot.
            // Neither operation switches source tabs or clears weak selections.
            return message;
        }
        fn importProfile(self: *Self, url: qt.QUrl, as_copy: bool) !qt.QVariant {
            const api = self.input(.api) orelse return qt.QVariant.new24("");
            if (self.source.registry == null) return qt.QVariant.new24("");
            const entry = try self.import_cache.get(api, url);
            const message = qt.QVariant.new3(entry.message);
            errdefer message.delete();
            if (entry.profile) |profile| {
                // Registry observers can clear the import cache during mutation.
                // Import-as-copy preserves the name/version, unlike the editor's
                // Copy & Edit action. Let the SDK assign its UUID and timestamps.
                const address = (if (as_copy)
                    try profiles.copyProfileForImport(@ptrCast(profile.ptr), message)
                else
                    try profiles.cloneProfile(@ptrCast(profile.ptr), message)) orelse return error.NativeEditorSnapshotFailed;
                const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
                defer snapshot.delete();
                if (!try self.source.mutateProfile(.store, self.selected, snapshot, message))
                    failure(if (as_copy) .importAsCopy else .importPrintSetting);
            } else failure(if (as_copy) .importAsCopy else .importPrintSetting);
            // Import does not end editing, change the source or refresh pending.
            return message;
        }
        fn importDiagnostic(self: *Self, method: Method, url: qt.QUrl) !qt.QVariant {
            const warnings = method == .qml_getImportKnobWarnings;
            if (self.input(.api) == null or self.source.registry == null)
                return if (warnings) qt.QVariant.new25(allocator, &.{}) else qt.QVariant.new24("");
            if (warnings) return self.import_cache.warnings(self.input(.api).?, url);
            return qt.QVariant.new3((try self.import_cache.get(self.input(.api).?, url)).message);
        }
        fn sourceDirectoryAction(self: *Self, method: Method, selection: qt.QVariant) !qt.QVariant {
            const tab = try tabs.fromVariant(selection);
            defer tab.delete();
            const directory = try tabs.directory(tab);
            defer directory.delete();
            if (!directory.isValid()) return qt.QVariant.new24("");
            const url = directory.toUrl();
            defer url.delete();
            const result = try self.source.directoryResult(if (method == .syncSourceTab) .sync else .remove, url);
            if (!result.success) failure(method);
            return result.message;
        }
        fn exportProfile(self: *Self, url: qt.QUrl, candidate: ?qt.QObject, clear: bool) !qt.QVariant {
            const profile = candidate orelse return qt.QVariant.new24("");
            const api = self.input(.api) orelse return qt.QVariant.new24("Not initialized");
            const message = qt.QVariant.new24("");
            defer message.delete();
            // Work on the native value snapshot: clearing fields must not change the
            // selected wrapper, pending profile, cached import or library contents.
            const address = try profiles.cloneProfile(@ptrCast(profile.ptr), message) orelse return error.NativeEditorSnapshotFailed;
            const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
            defer snapshot.delete();
            if (clear) {
                const result = try qml.invoke(snapshot, "qml_resetPublicFieldsFromMaterial()", &.{});
                result.delete();
            }
            const result = try catalog.exportResult(api, url, snapshot);
            if (!result.success) failure(if (clear) .exportPrintSettingClearingPublicFields else .exportPrintSetting);
            return result.message;
        }
        fn importConflict(self: *Self, method: Method, url: qt.QUrl) !qt.QVariant {
            if (self.input(.api)) |api| if (self.source.registry) |source| {
                const entry = try self.import_cache.get(api, url);
                if (entry.profile) |profile| {
                    // Material loading can notify QML observers which clear the
                    // import cache. The query keeps its own native snapshot alive.
                    const message = qt.QVariant.new24("");
                    defer message.delete();
                    const address = try profiles.cloneProfile(@ptrCast(profile.ptr), message) orelse return error.NativeEditorSnapshotFailed;
                    const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
                    defer snapshot.delete();
                    return switch (method) {
                        .qml_doesPrintSettingConflict => qt.QVariant.new8(try conflicts.doesConflict(source, snapshot)),
                        .qml_getImportConflictType => qt.QVariant.new4(@intFromEnum(try conflicts.kind(self.source, snapshot))),
                        .qml_getImportConflictContent => conflicts.content(source, snapshot, url),
                        else => unreachable,
                    };
                }
            };
            return switch (method) {
                .qml_doesPrintSettingConflict => qt.QVariant.new8(false),
                .qml_getImportConflictType => qt.QVariant.new4(@intFromEnum(conflicts.Kind.NoConflict)),
                .qml_getImportConflictContent => empty: {
                    const meta = try conflicts.contentMeta();
                    defer meta.delete();
                    break :empty qt.QVariant.new2(meta);
                },
                else => unreachable,
            };
        }
        fn setRegistry(self: *Self, value: ?qt.QObject) !void {
            if ((if (self.source.registry) |old| old.ptr else null) == (if (value) |next| next.ptr else null)) return;
            try self.source.setRegistry(value);
            try self.resolvePending();
            self.emit(.printSettingsRegistryChanged);
        }
        fn setKnobs(self: *Self, value: ?qt.QObject) !void {
            if (value == null and self.knobs == null) return;
            const next: ?qt.QVariant = if (value) |source| copy: {
                if (!source.inherits("knobs::MaterialProvider")) return error.ExpectedMaterialProvider;
                const meta = qt.QMetaType.fromName("knobs::MaterialProvider");
                defer meta.delete();
                if (!meta.isValid() or meta.sizeOf2() != registry.objects.material_provider.size or
                    !meta.isCopyConstructible() or !meta.isEqualityComparable()) return error.NativeMaterialProviderValueUnavailable;
                if (self.knobs) |old| if (meta.equals(old.constData(), @ptrCast(source.ptr))) return;
                // QVariant owns the native copy via the SDK's Qt metatype. Never
                // parent its QObject or detach it after publishing the const view.
                break :copy qt.QVariant.new44(meta, @ptrCast(source.ptr));
            } else null;
            const previous = self.knobs;
            self.knobs = next;
            if (previous) |old| old.delete();
            try self.resolvePending();
            self.emit(.knobsChanged);
        }
        fn resolvePending(self: *Self) !void {
            const source = self.source.registry orelse return;
            const value = self.knobs orelse return;
            const provider = qt.QObject{ .ptr = @ptrCast(@constCast(value.constData().?)) };
            const scene_value = provider.property("material_Scene");
            defer scene_value.delete();
            const scene_address = @as(*const ?*anyopaque, @ptrCast(@alignCast(scene_value.constData().?))).*;
            const scene = qt.QObject{ .ptr = @ptrCast(scene_address orelse return error.NativeMaterialSceneUnavailable) };
            const id_text = scene.property("identifier_persistentPrintSettingUUID");
            defer id_text.delete();
            const text = id_text.toString(allocator);
            defer allocator.free(text);
            const id = qt.QUuid.new6(text);
            defer id.delete();
            if (id.isNull()) return self.applyOnExit(null);
            const id_value = qml.variant(Type.QUuid, @ptrCast(id.ptr));
            defer id_value.delete();
            const found = try qml.invoke(source, "qml_findPrintSetting(QUuid)", &.{id_value});
            defer found.delete();
            const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(found.constData().?))).*;
            const profile: ?qt.QObject = if (address) |pointer| .{ .ptr = @ptrCast(pointer) } else null;
            defer if (profile) |object| object.delete();
            try self.applyOnExit(profile);
        }
        fn sourceTabs(self: *Self) !qt.QVariant {
            if (self.source.registry != null) return qt.QVariant.new3(self.source.sources);
            const custom = try tabs.builtin(.custom);
            defer custom.delete();
            const formlabs = try tabs.builtin(.formlabs);
            defer formlabs.delete();
            var values = [_]qt.QVariant{ custom, formlabs };
            return qt.QVariant.new20(&values);
        }
        fn customCount(self: *Self) !i32 {
            if (self.source.registry == null) return 0;
            const values = try self.source.profiles(self.selected);
            defer values.delete();
            const rows = values.toList(allocator);
            defer allocator.free(rows);
            defer for (rows) |row| row.delete();
            var count: i32 = 0;
            for (rows) |row| {
                const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(row.constData().?))).*;
                const object = qt.QObject{ .ptr = @ptrCast(address orelse return error.ExpectedNativePrintSetting) };
                const source = object.property("source");
                defer source.delete();
                if (source.toInt() == @intFromEnum(tabs.Source.custom)) count += 1;
            }
            return count;
        }
        fn operationAt(index: i32) Method {
            if (!public_contract) return @enumFromInt(index);
            const callback_start: i32 = std.enums.values(Signal).len + std.enums.values(PublicMethod).len;
            if (index >= callback_start) return @enumFromInt(@intFromEnum(Method.inputDestroyed) + index - callback_start);
            return @as(PublicMethod, @enumFromInt(index)).operation();
        }
        fn failure(method: Method) void {
            if (public_contract) inline for (std.enums.values(PublicMethod)) |entry| {
                if (entry.operation() == method) report(@tagName(entry), "native_operation_failed");
            };
        }
        pub fn dispatch(self: *Self, call: i32, index: i32, args: qml.Args) !void {
            if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (@as(Field, @enumFromInt(index))) {
                .printSettingsApi => pointerResult(args, self.input(.api)),
                .printSettingsRegistry => pointerResult(args, self.source.registry),
                .knobs => qml.arg(?*const anyopaque, args, 0).* = if (self.knobs) |value| value.constData() else null,
                .selectedPrintSetting => pointerResult(args, self.input(.profile)),
                .selectedAlgorithmProfile => pointerResult(args, self.input(.algorithm)),
                .printSettingToApplyOnExit => {
                    const snapshot: ?qt.QObject = if (self.pending) |value| copy: {
                        const message = qt.QVariant.new24("");
                        defer message.delete();
                        const address = try profiles.cloneProfile(@ptrCast(value.ptr), message) orelse return error.NativeEditorSnapshotFailed;
                        const object = qt.QObject{ .ptr = @ptrCast(address) };
                        // The original getter publishes a fresh JS-owned wrapper
                        // on every read, independent of the retained native value.
                        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                        break :copy object;
                    } else null;
                    pointerResult(args, snapshot);
                },
                .selectedSourceTab, .sourceTabs => |field| {
                    const value = if (field == .selectedSourceTab) qt.QVariant.new3(self.selected) else try self.sourceTabs();
                    defer value.delete();
                    const id = if (field == .selectedSourceTab) Type.QVariant else Type.QVariantList;
                    qt.QMetaType.destruct(id, args[0].?);
                    _ = qt.QMetaType.construct(id, args[0].?, if (field == .selectedSourceTab) @ptrCast(value.ptr) else value.constData());
                },
                .customPrintSettingCountInTab => qml.arg(i32, args, 0).* = try self.customCount(),
                .isSelecting => qml.arg(bool, args, 0).* = self.state == .selecting,
                .isEditing => qml.arg(bool, args, 0).* = self.state != .selecting,
                .isEditingPrintSetting => qml.arg(bool, args, 0).* = self.state == .public_fields or self.state == .private_fields,
                .isEditingPublicFields => qml.arg(bool, args, 0).* = self.state == .public_fields,
                .isEditingPrivateFields => qml.arg(bool, args, 0).* = self.state == .private_fields,
                .isEditingAlgorithmProfile, .isEditingAlgorithmProfilePrivateFields => qml.arg(bool, args, 0).* = self.state == .algorithm_private_fields,
                .isEditingAlgorithmProfilePublicFields => qml.arg(bool, args, 0).* = false,
            } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
                const field: Field = @enumFromInt(index);
                if (field == .selectedSourceTab or @intFromEnum(field) > 2) return error.ReadOnlyEditorProperty;
                const value = objectArg(args, 0);
                switch (field) {
                    .printSettingsApi => {
                        if (value) |object| if (!object.inherits("PreForm::PrintSettings::I_PrintSettingsApi")) return error.ExpectedPrintSettingsApi;
                        if (self.setInput(.api, value)) self.emit(.printSettingsApiChanged);
                    },
                    .printSettingsRegistry => try self.setRegistry(value),
                    .knobs => try self.setKnobs(value),
                    else => unreachable,
                }
            } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index >= std.enums.values(Signal).len) switch (operationAt(index)) {
                .qml_editPublicFields => try self.editPublicFields(objectArg(args, 1)),
                .qml_editPrivateFields, .qml_editAlgorithmProfilePrivateFields => |method| {
                    if (objectArg(args, 1) == null or (method == .qml_editAlgorithmProfilePrivateFields and objectArg(args, 2) == null)) return;
                    report(@tagName(method), "private_settings_unavailable");
                    qt.QCoreApplication.exit1(1);
                },
                .qml_selectSourceTab => try self.selectSourceTab(.{ .ptr = @ptrCast(args[1].?) }),
                .qml_cancelEditing => self.cancelEditing(),
                .qml_applyPrintSettingOnExit => try self.applyOnExit(objectArg(args, 1)),
                .savePrintSetting, .erasePrintSetting => |method| {
                    const message = if (method == .savePrintSetting) try self.savePrintSetting(objectArg(args, 1)) else try self.erasePrintSetting(objectArg(args, 1));
                    defer message.delete();
                    if (!public_contract) if (args[0]) |result| {
                        qt.QMetaType.destruct(Type.QString, result);
                        _ = qt.QMetaType.construct(Type.QString, result, message.constData());
                    };
                },
                .saveAlgorithmProfile, .eraseAlgorithmProfile => |method| {
                    const message = try self.mutateAlgorithm(if (method == .saveAlgorithmProfile) .save else .erase, objectArg(args, 1), objectArg(args, 2));
                    defer message.delete();
                    if (!public_contract) if (args[0]) |result| {
                        qt.QMetaType.destruct(Type.QString, result);
                        if (qt.QMetaType.construct(Type.QString, result, message.constData()) == null) return error.NativeEditorAlgorithmReturnFailed;
                    };
                },
                .eraseCustomPrintSettings => {
                    const meta = qt.QMetaType.fromName("QList<QUuid>");
                    defer meta.delete();
                    const input_ids = qt.QVariant.new44(meta, args[1].?);
                    defer input_ids.delete();
                    if (!input_ids.canConvert2(Type.QVariantList)) return error.EditorUuidListConversionUnavailable;
                    const ids = input_ids.toList(allocator);
                    defer allocator.free(ids);
                    defer for (ids) |id| id.delete();
                    const messages = try self.eraseCustomPrintSettings(ids);
                    defer messages.delete();
                    if (!public_contract) if (args[0]) |result| {
                        qt.QMetaType.destruct(Type.QStringList, result);
                        _ = qt.QMetaType.construct(Type.QStringList, result, messages.constData());
                    };
                },
                .qml_clearImportCache => self.import_cache.clear(),
                .qml_openSourceTab => {
                    const tab = try tabs.fromVariant(.{ .ptr = @ptrCast(args[1].?) });
                    defer tab.delete();
                    const directory = try tabs.directory(tab);
                    defer directory.delete();
                    if (directory.isValid()) {
                        const url = directory.toUrl();
                        defer url.delete();
                        _ = qt.QDesktopServices.openUrl(url);
                    }
                },
                .syncSourceTab, .removeSourceTab, .removeConfigurableSourceDir, .qml_addConfigurableSourceDir, .exportPrintSetting, .exportPrintSettingClearingPublicFields => |method| {
                    const value = switch (method) {
                        .qml_addConfigurableSourceDir => try self.source.changeDirectory(.add, .{ .ptr = @ptrCast(args[1].?) }),
                        .syncSourceTab, .removeSourceTab => try self.sourceDirectoryAction(method, .{ .ptr = @ptrCast(args[1].?) }),
                        .removeConfigurableSourceDir => remove: {
                            const pointer = qml.arg(?*anyopaque, args, 1).*;
                            if (pointer == null or self.source.registry == null) break :remove qt.QVariant.new24("");
                            const meta = qt.QMetaType.fromName("PreForm::PrintSettings::Editor::PrintSettingsSourceTab");
                            defer meta.delete();
                            if (!meta.isValid()) return error.EditorSourceTabTypeUnavailable;
                            const tab = qt.QVariant.new44(meta, pointer);
                            defer tab.delete();
                            break :remove try self.sourceDirectoryAction(method, tab);
                        },
                        .exportPrintSetting, .exportPrintSettingClearingPublicFields => try self.exportProfile(.{ .ptr = @ptrCast(args[1].?) }, objectArg(args, 2), method == .exportPrintSettingClearingPublicFields),
                        else => unreachable,
                    };
                    defer value.delete();
                    if (!public_contract or method == .qml_addConfigurableSourceDir) if (args[0]) |result| {
                        qt.QMetaType.destruct(Type.QString, result);
                        if (qt.QMetaType.construct(Type.QString, result, value.constData()) == null) return error.NativeEditorFileReturnFailed;
                    };
                },
                .qml_doesPrintSettingConflict, .qml_getImportConflictType, .qml_getImportConflictContent => |method| {
                    const value = try self.importConflict(method, .{ .ptr = @ptrCast(args[1].?) });
                    defer value.delete();
                    const type_id = value.typeId();
                    if (public_contract and method == .qml_getImportConflictType) {
                        if (args[0] != null) qml.arg(i32, args, 0).* = value.toInt();
                        return;
                    }
                    if (args[0]) |result| {
                        qt.QMetaType.destruct(type_id, result);
                        if (qt.QMetaType.construct(type_id, result, value.constData()) == null) return error.NativeEditorConflictReturnFailed;
                    }
                },
                .qml_getImportErrorMessage, .qml_getImportKnobWarnings, .importPrintSetting, .importAsCopy => |method| {
                    const url = qt.QUrl{ .ptr = @ptrCast(args[1].?) };
                    const value = if (method == .importPrintSetting or method == .importAsCopy)
                        try self.importProfile(url, method == .importAsCopy)
                    else
                        try self.importDiagnostic(method, url);
                    defer value.delete();
                    const type_id = if (method == .qml_getImportKnobWarnings) Type.QStringList else Type.QString;
                    if (!public_contract or (method != .importPrintSetting and method != .importAsCopy)) if (args[0]) |result| {
                        qt.QMetaType.destruct(type_id, result);
                        _ = qt.QMetaType.construct(type_id, result, value.constData());
                    };
                },
                .sourcesChanged => self.emit(.sourceTabsChanged),
                .profilesChanged => self.emit(.customPrintSettingCountInTabChanged),
                .inputDestroyed => {
                    const destroyed = objectArg(args, 1) orelse return;
                    // QPointer invalidation is silent in the release controller.
                    for (&self.inputs) |*entry| if (entry.value) |value| {
                        if (value.ptr == destroyed.ptr) entry.clear();
                    };
                },
            };
        }
    };
}
fn appendMessage(messages: *std.ArrayList([]const u8), value: qt.QVariant) !void {
    const text = value.toString(allocator);
    errdefer allocator.free(text);
    try messages.append(allocator, text);
}
fn containsId(ids: []const qt.QVariant, value: qt.QVariant) !bool {
    if (value.typeId() != Type.QUuid) return error.NativePrintSettingIdTypeMismatch;
    const meta = value.metaType();
    defer meta.delete();
    for (ids) |id| if (meta.equals(id.constData(), value.constData())) return true;
    return false;
}
fn sameId(left: qt.QObject, right: qt.QObject) !bool {
    const a = left.property("id");
    defer a.delete();
    const b = right.property("id");
    defer b.delete();
    if (a.typeId() != Type.QUuid or b.typeId() != Type.QUuid) return error.NativePrintSettingIdTypeMismatch;
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}
fn typedPointer(comptime name: [:0]const u8, value: qt.QObject) qt.QVariant {
    const meta = qt.QMetaType.fromName(name);
    defer meta.delete();
    var pointer: ?*anyopaque = @ptrCast(value.ptr);
    return qt.QVariant.new44(meta, @ptrCast(&pointer));
}
fn objectArg(args: qml.Args, index: usize) ?qt.QObject {
    return if (qml.arg(?*anyopaque, args, index).*) |address| .{ .ptr = @ptrCast(address) } else null;
}
fn pointerResult(args: qml.Args, value: ?qt.QObject) void {
    qml.arg(?*anyopaque, args, 0).* = if (value) |object| @ptrCast(object.ptr) else null;
}
