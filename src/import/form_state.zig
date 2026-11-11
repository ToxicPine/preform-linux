//! Legacy FORM state flow. Future geometry stays private until one SDK command.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const loader_module = @import("../project/loader.zig");
const history = @import("../project/history.zig");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const RootedObjects = @import("../qt/rooted_objects.zig").RootedObjects;
const Object = qml.Object(State);
const LoaderObject = qml.Object(loader_module.Loader);
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const dependencies = .{ "printSettingsRegistry", "pluginManager", "projectInfo", "commandRunner" };
const target_signals = .{ "2sceneChanged()", "2activeBuildVolumeIndexChanged()", "2activePrintSettingChanged()", "2buildVolumeCountChanged()" };
const Interaction = enum(c_int) { Idle, LoadingFORM, PromptWarnings, PromptErrors, PromptMaterialSwitch, Finished, Canceled, Aborted, CheckWarnings, CheckMerge, CheckSupports };

pub const State = struct {
    object: qt.QObject,
    loader: *loader_module.Loader,
    configured: [dependencies.len]?*anyopaque = @splat(null),
    interaction: Interaction = .Idle,
    headless: bool = false,
    scan: bool = false,
    operation_headless: bool = false,
    operation_scan: bool = false,
    file: qt.QUrl,
    source: qt.QUrl,
    warnings: qt.QVariant,
    errors: qt.QVariant,
    ids: qt.QVariant,
    future: ?qt.QObject = null,
    read_task: ?qt.QObject = null,
    target: ?qt.QObject = null,
    target_changed: bool = false,
    committing: bool = false,
    replace_project: bool = false,
    volume: i32 = -1,
    owned: RootedObjects = .{},

    pub fn register() !void {
        try Object.register("LibPreForm", "QmlImportFORMState");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "interactionChanged()", "stateChanged()", "importedModelIdsChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        const enumeration = builder.addEnumerator("LoadInteraction");
        defer enumeration.delete();
        inline for (std.meta.fields(Interaction)) |field| _ = enumeration.addKey(field.name, field.value);
        inline for (.{
            .{ "on_Task_returning(PreForm::Task::I_Task::ReturnStatus)", "void" },
            .{ "qml_StartFORMLoading()", "void" },
            .{ "qml_ProcessFORMLoading()", "QObject*" },
            .{ "qml_IsInProcessingState()", "bool" },
            .{ "qml_AcceptWarnings()", "void" },
            .{ "qml_GetWarnings()", "QString" },
            .{ "qml_GetErrors()", "QString" },
            .{ "qml_ApplyImportedSupports(QVariantMap)", "void" },
            .{ "qml_DeleteImportedSupports()", "void" },
            .{ "qml_CancelMaterialSwitch()", "void" },
            .{ "qml_Reset()", "void" },
            .{ "targetChanged()", "void" },
        }, 0..) |entry, index| {
            const method = if (index == 0 or index == 11) builder.addSlot(entry[0]) else builder.addMethod2(entry[0], entry[1]);
            if (index == 0 or index == 11) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (.{
            .{ "currentInteraction", "int", 0 },
            .{ "headlessMode", "bool", 1 },
            .{ "scanToModelMode", "bool", 1 },
            .{ "fileUrl", "QUrl", 1 },
            .{ "importedModelIds", "QVariantList", 2 },
        }, 0..) |entry, index| {
            const property = builder.addProperty32(entry[0], entry[1], entry[2]);
            property.setReadable(true);
            property.setWritable(index > 0 and index < 4);
            property.delete();
        }
        inline for (dependencies) |name| {
            const property = builder.addProperty(name, "QObject*");
            property.setReadable(true);
            property.setWritable(true);
            property.delete();
        }
        // The support dialog must inspect this future scene, whose IDs are
        // exactly importedModelIds, rather than the unmodified live scene.
        const future = builder.addProperty32("futureScene", "QObject*", 2);
        future.setReadable(true);
        future.setWritable(false);
        future.delete();
    }

    pub fn init(object: qt.QObject) !*State {
        const child = try LoaderObject.create(object);
        errdefer child.delete();
        const self = try allocator.create(State);
        self.* = .{ .object = object, .loader = LoaderObject.from(child), .file = qt.QUrl.new(), .source = qt.QUrl.new(), .warnings = qt.QVariant.new24(""), .errors = qt.QVariant.new24(""), .ids = qt.QVariant.new20(&.{}) };
        return self;
    }

    pub fn deinit(self: *State) void {
        self.reset(false);
        self.file.delete();
        self.source.delete();
        self.warnings.delete();
        self.errors.delete();
        self.ids.delete();
        self.owned.deinit();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *State, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty or call == Call.WriteProperty) {
            if (index >= 5 and index < 9) {
                if (call == Call.ReadProperty) qml.arg(?*anyopaque, args, 0).* = self.configured[@intCast(index - 5)] else self.configured[@intCast(index - 5)] = qml.arg(?*anyopaque, args, 0).*;
            } else if (index == 0) {
                qml.arg(c_int, args, 0).* = @intFromEnum(self.interaction);
            } else if (index == 1 or index == 2) {
                const field = if (index == 1) &self.headless else &self.scan;
                if (call == Call.ReadProperty) qml.arg(bool, args, 0).* = field.* else {
                    field.* = qml.arg(bool, args, 0).*;
                    self.emit(1);
                }
            } else if (index == 3) {
                if (call == Call.ReadProperty) copyValue(Type.QUrl, args, @ptrCast(self.file.ptr)) else {
                    const copied = qt.QUrl.new2(qt.QUrl{ .ptr = @ptrCast(args[0].?) });
                    defer copied.delete();
                    self.file.swap(copied);
                    self.emit(1);
                }
            } else if (index == 4) {
                copyValue(Type.QVariantList, args, self.ids.constData().?);
            } else {
                std.debug.assert(index == 9);
                qml.arg(?*anyopaque, args, 0).* = if (self.future) |scene| @ptrCast(scene.ptr) else null;
            }
            return;
        }
        if (call != Call.InvokeMetaMethod or index < 3) return;
        self.invoke(index, args) catch |err| self.fail(@errorName(err));
    }

    fn invoke(self: *State, index: i32, args: qml.Args) !void {
        switch (index) {
            3 => {
                if (self.interaction != .LoadingFORM or self.read_task == null or self.object.sender().ptr != self.read_task.?.ptr) return;
                switch (qml.arg(ReturnStatus, args, 1).*) {
                    .succeeded => try self.loaded(),
                    .failed => self.failLoader(),
                    .canceled => self.transition(.Canceled),
                    else => {},
                }
            },
            4 => try self.begin(),
            5 => {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
                if (self.interaction != .LoadingFORM or self.read_task != null) return;
                try self.validate();
                const pointer = try self.loader.createTask(self.source, true) orelse {
                    self.failLoader();
                    return;
                };
                const task = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer) });
                self.read_task = task;
                const connection = qt.QObject.connect5(task, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1on_Task_returning(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
                connection.delete();
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = pointer;
            },
            6 => if (args[0] != null) {
                qml.arg(bool, args, 0).* = self.interaction == .LoadingFORM;
            },
            7 => if (self.interaction == .PromptWarnings) try self.prepare(),
            8, 9 => copyValue(Type.QString, args, (if (index == 8) self.warnings else self.errors).constData().?),
            10 => if (self.interaction == .PromptMaterialSwitch) {
                const map = qml.variant(Type.QVariantMap, args[1].?);
                defer map.delete();
                try self.resolveSupports(map);
            },
            11 => if (self.interaction == .PromptMaterialSwitch) try self.clearSupports(),
            12 => if (self.interaction == .PromptMaterialSwitch) self.transition(.Canceled),
            13 => self.reset(true),
            14 => if (!self.committing and self.interaction != .Idle and self.interaction != .Finished and self.interaction != .Canceled and self.interaction != .Aborted) {
                self.target_changed = true;
            },
            else => unreachable,
        }
    }

    fn validate(self: *State) !void {
        const configured = try native_context.get();
        const runner = history.availableRunner() orelse return error.ProjectHistoryBusy;
        const expected = [_]?*anyopaque{ configured.settings_registry, configured.plugin_manager, configured.project_info, @ptrCast(runner.ptr) };
        for (expected, self.configured) |want, actual| if (want != actual) return error.UnsupportedFormImportDependency;
        if (self.target_changed) return error.FormImportTargetChanged;
    }

    fn begin(self: *State) !void {
        if (self.interaction == .LoadingFORM) return;
        self.reset(true);
        self.operation_headless = self.headless;
        self.operation_scan = self.scan;
        try self.validate();
        const copied = qt.QUrl.new2(self.file);
        defer copied.delete();
        self.source.swap(copied);
        const info = qt.QObject{ .ptr = @ptrCast(self.configured[2]) };
        const active = info.property("activeBuildVolumeIndex");
        defer active.delete();
        self.volume = active.toInt();
        if (self.volume < 0) return error.FormImportTargetUnavailable;
        self.target = info;
        inline for (target_signals) |signature| {
            const connection = qt.QObject.connect5(info, signature, self.object, "1targetChanged()", qt.qnamespace_enums.ConnectionType.UniqueConnection);
            connection.delete();
        }
        self.transition(.LoadingFORM);
    }

    fn loaded(self: *State) !void {
        try self.validate();
        const metadata = try self.loader.resultMetadata();
        defer metadata.delete();
        var fields = metadata.toMap(allocator);
        defer freeMap(&fields);
        const present = fields.get("hasProject") orelse return error.FormReaderReturnedNoProject;
        if (!present.toBool()) return error.FormReaderReturnedNoProject;
        const errors = try metadataText(metadata, "fatalErrors");
        defer errors.delete();
        const text = errors.toString(allocator);
        defer allocator.free(text);
        if (text.len > 0) {
            self.errors.swap(errors);
            self.transition(if (self.operation_headless) .Aborted else .PromptErrors);
            return;
        }
        const warnings = try metadataText(metadata, "warnings");
        defer warnings.delete();
        self.warnings.swap(warnings);
        const warning_text = self.warnings.toString(allocator);
        defer allocator.free(warning_text);
        if (warning_text.len > 0 and !self.operation_headless) self.transition(.PromptWarnings) else try self.prepare();
    }

    fn prepare(self: *State) !void {
        try self.validate();
        const snapshots = try self.loader.prepareModelsResult();
        defer snapshots.delete();
        const scenes = snapshots.toList(allocator);
        defer allocator.free(scenes);
        defer for (scenes) |value| value.delete();
        if (scenes.len == 0) return error.FormPreparedScenesUnavailable;
        for (scenes) |value| _ = try self.owned.adopt(self.object, try objectValue(value));
        const info = self.target.?;
        const live_value = info.property("scene");
        defer live_value.delete();
        const live = try objectValue(live_value);
        const engine = qt.QQmlEngine.contextForObject(self.object).engine();
        const wrapper = engine.newQObject(live);
        defer wrapper.delete();
        const old_ids = sceneIds(live);
        defer old_ids.delete();
        const count = live.property("modelCount");
        defer count.delete();
        self.replace_project = !self.operation_scan and count.toInt() == 0;
        if (self.replace_project) {
            try self.commit();
            return;
        }
        const matches = try self.loader.preparedSupportSettingsMatch();
        defer matches.delete();
        const flags = matches.toList(allocator);
        defer allocator.free(flags);
        defer for (flags) |value| value.delete();
        if (flags.len != scenes.len) return error.FormSupportComparisonFailed;
        var incompatible = false;
        for (scenes, flags) |value, match| {
            const scene = try objectValue(value);
            const supported = sceneIdsWithSupports(scene);
            defer supported.delete();
            const ids = supported.toList(allocator);
            defer allocator.free(ids);
            defer for (ids) |id| id.delete();
            incompatible = incompatible or (!match.toBool() and ids.len > 0);
        }
        // Preserve contact locations for the dialog; the native merge would
        // otherwise clear incompatible supports before they can be rebuilt.
        const setting = info.property("activePrintSetting");
        defer setting.delete();
        if (!try self.loader.retargetModelsResult(@ptrCast((try objectValue(setting)).ptr))) return error.FormRetargetingFailed;
        const pointer = try self.loader.mergedModelsScene() orelse return error.FormMergeFailed;
        self.future = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer) });
        const incoming_ids = sceneIds(self.future.?);
        defer incoming_ids.delete();
        const ids = try difference(incoming_ids, old_ids);
        defer ids.delete();
        self.ids.swap(ids);
        self.emit(2);
        if (incompatible) {
            if (self.operation_scan or self.operation_headless) try self.clearSupports() else self.transition(.PromptMaterialSwitch);
        } else try self.commit();
    }

    fn clearSupports(self: *State) !void {
        var replacements: std.array_hash_map.String(qt.QVariant) = .{};
        defer {
            for (replacements.keys()) |key| allocator.free(key);
            for (replacements.values()) |value| value.delete();
            replacements.deinit(allocator);
        }
        const ids = self.ids.toList(allocator);
        defer allocator.free(ids);
        defer for (ids) |value| value.delete();
        for (ids) |value| {
            const key = value.toString(allocator);
            errdefer allocator.free(key);
            try replacements.put(allocator, key, qt.QVariant.new());
        }
        const map = qt.QVariant.new22(allocator, replacements);
        defer map.delete();
        try self.resolveSupports(map);
    }

    fn resolveSupports(self: *State, map: qt.QVariant) !void {
        try self.validate();
        var fields = map.toMap(allocator);
        defer freeMap(&fields);
        const allowed = self.ids.toList(allocator);
        defer allocator.free(allowed);
        defer for (allowed) |value| value.delete();
        for (fields.keys()) |key| {
            const id = qt.QUuid.fromString(key);
            defer id.delete();
            const canonical = id.toString(allocator);
            defer allocator.free(canonical);
            if (!contains(allowed, canonical)) return error.FormSupportModelNotImported;
        }
        const scene = self.future orelse return error.FormMergedSceneUnavailable;
        const pointer = self.loader.sceneWithSupports(@ptrCast(scene.ptr), map.constData().?) orelse return error.FormSupportReplacementFailed;
        self.future = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer) });
        self.emit(2);
        try self.commit();
    }

    fn commit(self: *State) !void {
        try self.validate();
        self.committing = true;
        defer self.committing = false;
        if (self.replace_project) {
            if (!try self.loader.importResult()) return error.FormImportFailed;
            const value = self.target.?.property("scene");
            defer value.delete();
            const scene = try objectValue(value);
            const wrapper = qt.QQmlEngine.contextForObject(self.object).engine().newQObject(scene);
            defer wrapper.delete();
            const ids = sceneIds(scene);
            defer ids.delete();
            self.ids.swap(ids);
            self.emit(2);
        } else if (!try history.pushScene(self.future orelse return error.FormMergedSceneUnavailable, self.volume, "Import FORM")) return error.FormSceneCommitFailed;
        self.transition(.Finished);
    }

    fn reset(self: *State, notify: bool) void {
        if (self.target) |info| inline for (target_signals) |signature| {
            _ = info.disconnect32(signature, self.object, "1targetChanged()");
        };
        self.target = null;
        self.target_changed = false;
        self.committing = false;
        self.future = null;
        self.read_task = null;
        self.owned.clear();
        const ids = qt.QVariant.new20(&.{});
        defer ids.delete();
        self.ids.swap(ids);
        inline for (.{ "warnings", "errors" }) |field| {
            const empty = qt.QVariant.new24("");
            defer empty.delete();
            @field(self, field).swap(empty);
        }
        if (notify) {
            self.emit(2);
            self.transition(.Idle);
        } else self.interaction = .Idle;
    }

    fn failLoader(self: *State) void {
        const text = self.loader.message.toString(allocator);
        defer allocator.free(text);
        self.fail(if (text.len > 0) text else "The FORM project could not be loaded");
    }

    fn fail(self: *State, text: []const u8) void {
        const value = qt.QVariant.new24(text);
        defer value.delete();
        self.errors.swap(value);
        self.transition(if (self.operation_headless) .Aborted else .PromptErrors);
    }

    fn transition(self: *State, interaction: Interaction) void {
        if (self.interaction == interaction) return;
        self.interaction = interaction;
        self.emit(0);
    }

    fn emit(self: *State, signal: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, signal, &args);
    }
};

fn copyValue(type_id: i32, args: qml.Args, source: *const anyopaque) void {
    if (args[0]) |destination| {
        qt.QMetaType.destruct(type_id, destination);
        _ = qt.QMetaType.construct(type_id, destination, source);
    }
}

fn objectValue(value: qt.QVariant) !qt.QObject {
    if (value.constData() == null or value.isNull()) return error.FormNativeObjectUnavailable;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.FormNativeObjectUnavailable;
    return .{ .ptr = @ptrCast(pointer) };
}

fn sceneProperty(scene: qt.QObject, name: [:0]const u8) qt.QVariant {
    const value = scene.property(name);
    defer value.delete();
    return (qt.QJSValue{ .ptr = @ptrCast(value.data().?) }).toVariant();
}

fn sceneIds(scene: qt.QObject) qt.QVariant {
    return sceneProperty(scene, "modelIds");
}

fn sceneIdsWithSupports(scene: qt.QObject) qt.QVariant {
    return sceneProperty(scene, "haveSupportsModelIds");
}

fn contains(values: []const qt.QVariant, key: []const u8) bool {
    for (values) |value| {
        const text = value.toString(allocator);
        defer allocator.free(text);
        if (std.mem.eql(u8, key, text)) return true;
    }
    return false;
}

fn difference(incoming: qt.QVariant, previous: qt.QVariant) !qt.QVariant {
    const old = previous.toList(allocator);
    defer allocator.free(old);
    defer for (old) |value| value.delete();
    const new = incoming.toList(allocator);
    defer allocator.free(new);
    defer for (new) |value| value.delete();
    var result: std.ArrayList(qt.QVariant) = .empty;
    defer result.deinit(allocator);
    for (new) |value| {
        const key = value.toString(allocator);
        defer allocator.free(key);
        if (!contains(old, key)) try result.append(allocator, value);
    }
    return qt.QVariant.new20(result.items);
}

fn metadataText(metadata: qt.QVariant, name: [:0]const u8) !qt.QVariant {
    var fields = metadata.toMap(allocator);
    defer freeMap(&fields);
    const value = fields.get(name) orelse return error.FormReaderMessagesUnavailable;
    const strings = value.toStringList(allocator);
    defer {
        for (strings) |text| allocator.free(text);
        allocator.free(strings);
    }
    const text = try std.mem.join(allocator, "\n\n", strings);
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}

fn freeMap(map: *std.array_hash_map.String(qt.QVariant)) void {
    for (map.keys()) |key| allocator.free(key);
    for (map.values()) |value| value.delete();
    map.deinit(allocator);
}
