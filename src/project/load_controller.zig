//! Desktop FORM decisions; native tasks, profiles and scenes remain SDK-owned.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const profiles = @import("../print_settings/resolver.zig");
const loader_module = @import("loader.zig");
const registry = @import("server_registry");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const RootedObjects = @import("../qt/rooted_objects.zig").RootedObjects;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const LoaderObject = qml.Object(loader_module.Loader);
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const dependencies = .{ "projectInfo", "commandHistory", "registry", "printSettingsApi", "pluginManager", "projectModifiedTracker" };
const Method = enum(i32) {
    conflictDetected,
    incompatibleSupportsDetected,
    succeeded,
    warn,
    @"error",
    dispatchLoadFormFile,
    resolveConflictByKeeping,
    resolveConflictBySavingACopy,
    ackWarning,
    supportCompatibilityResolved,
    cancelSupportResolution,
    dispatchPreserveSupports,
    getSupportGenerationError,
    readReturned,
    resolvePending,
    supportReturned,
    resolutionReturned,
};
const Phase = enum { idle, reading, deciding, conflict, resolving, warning, support_choice, supporting, done, failed };
const SupportContext = struct { scene: qt.QObject, backend: qt.QObject };
const SupportTask = struct { object: qt.QObject, status: ?ReturnStatus = null };

pub const Controller = struct {
    object: qt.QObject,
    loader: *loader_module.Loader,
    timer: qt.QTimer,
    configured: [dependencies.len]?*anyopaque = @splat(null),
    recovery: bool = false,
    models_only: bool = false,
    operation_recovery: bool = false,
    operation_models_only: bool = false,
    pristine: bool = false,
    decisions_read: bool = false,
    new_profiles_processed: bool = false,
    read_task: qt.QObject = .{ .ptr = null },
    source: qt.QUrl,
    phase: Phase = .idle,
    owned: RootedObjects = .{},
    incoming: std.ArrayList(qt.QObject) = .empty,
    conflicts: std.ArrayList(qt.QObject) = .empty,
    warnings: std.ArrayList(qt.QVariant) = .empty,
    warning_index: usize = 0,
    conflict_index: usize = 0,
    resolution: i32 = 0,
    save_copy: bool = false,
    apply_all: bool = false,
    scenes: std.ArrayList(qt.QObject) = .empty,
    needs_supports: std.ArrayList(bool) = .empty,
    support_contexts: std.ArrayList(SupportContext) = .empty,
    support_tasks: std.ArrayList(SupportTask) = .empty,

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "LoadFormFileController");
        try Object.alias("LibPreForm", "LoadFormFileController");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "conflictDetected(QVariant)", "incompatibleSupportsDetected()", "succeeded()", "warn(QVariant)", "error(QVariant)" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{
            .{ "dispatchLoadFormFile(QUrl)", "QObject*" },
            .{ "resolveConflictByKeeping(int,bool)", "QObject*" },
            .{ "resolveConflictBySavingACopy(bool)", "QObject*" },
            .{ "ackWarning()", "void" },
            .{ "supportCompatibilityResolved()", "void" },
            .{ "cancelSupportResolution()", "void" },
            .{ "dispatchPreserveSupports()", "QVariantList" },
            .{ "getSupportGenerationError()", "QString" },
            .{ "readReturned(PreForm::Task::I_Task::ReturnStatus)", "void" },
            .{ "resolvePending()", "QString" },
            .{ "supportReturned(PreForm::Task::I_Task::ReturnStatus)", "void" },
            .{ "resolutionReturned(PreForm::Task::I_Task::ReturnStatus)", "void" },
        }, 0..) |entry, index| {
            const method = if (index >= 8) builder.addSlot(entry[0]) else builder.addMethod2(entry[0], entry[1]);
            if (index >= 8) {
                method.setReturnType(entry[1]);
                method.setAccess(qt.qmetaobject_enums.Access.Private);
            }
            method.delete();
        }
        inline for (dependencies) |name| {
            const property = builder.addProperty(name, "QObject*");
            property.setReadable(true);
            property.setWritable(true);
            property.delete();
        }
        inline for (.{ "autoSaveRecovery", "modelsOnly" }) |name| {
            const property = builder.addProperty(name, "bool");
            property.setReadable(true);
            property.setWritable(true);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Controller {
        const child = try LoaderObject.create(object);
        errdefer child.delete();
        const self = try allocator.create(Controller);
        self.* = .{ .object = object, .loader = LoaderObject.from(child), .source = qt.QUrl.new(), .timer = qt.QTimer.new2(object) };
        self.timer.setSingleShot(true);
        self.timer.onTimeout(advanceTimer);
        return self;
    }

    pub fn deinit(self: *Controller) void {
        self.reset();
        self.timer.delete();
        self.source.delete();
        self.owned.deinit();
        self.incoming.deinit(allocator);
        self.conflicts.deinit(allocator);
        self.warnings.deinit(allocator);
        self.scenes.deinit(allocator);
        self.needs_supports.deinit(allocator);
        self.support_contexts.deinit(allocator);
        self.support_tasks.deinit(allocator);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty or call == Call.WriteProperty) {
            if (index < dependencies.len) {
                if (call == Call.ReadProperty) qml.arg(?*anyopaque, args, 0).* = self.configured[@intCast(index)] else self.configured[@intCast(index)] = qml.arg(?*anyopaque, args, 0).*;
            } else {
                const field = if (index == dependencies.len) &self.recovery else &self.models_only;
                if (call == Call.ReadProperty) qml.arg(bool, args, 0).* = field.* else field.* = qml.arg(bool, args, 0).*;
            }
            return;
        }
        if (call != Call.InvokeMetaMethod or index < 5) return;
        const method: Method = @enumFromInt(index);
        switch (method) {
            .dispatchLoadFormFile => {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
                const handle = self.begin(.{ .ptr = @ptrCast(args[1].?) }) catch |err| {
                    if (err == error.FormControllerBusy) return;
                    try self.fail(@errorName(err));
                    return;
                };
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = handle;
            },
            .readReturned => {
                if (self.phase != .reading or self.object.sender().ptr != self.read_task.ptr) return;
                switch (qml.arg(ReturnStatus, args, 1).*) {
                    .succeeded => {
                        self.phase = .deciding;
                        self.timer.start(0);
                    },
                    .failed => try self.failLoader(),
                    .canceled => self.phase = .idle,
                    else => {},
                }
            },
            .resolveConflictByKeeping, .resolveConflictBySavingACopy => {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
                if (self.phase != .conflict) return;
                self.save_copy = method == .resolveConflictBySavingACopy;
                self.resolution = if (self.save_copy) 0 else qml.arg(i32, args, 1).*;
                self.apply_all = qml.arg(bool, args, if (self.save_copy) 1 else 2).*;
                if (!self.save_copy) {
                    const content = try profiles.importConflictContent(@ptrCast(self.conflicts.items[self.conflict_index].ptr), self.source, 0);
                    defer content.delete();
                    var valid = false;
                    inline for (.{ "firstKeepResolution", "secondKeepResolution", "dismissResolution" }) |name| {
                        const value = try qml.gadgetProperty(content, name);
                        defer value.delete();
                        valid = valid or value.toInt() == self.resolution;
                    }
                    if (!valid) return;
                }
                self.phase = .resolving;
                const label = qt.QVariant.new24("Applying Print Setting…");
                defer label.delete();
                const signature = qt.QVariant.new24("resolvePending()");
                defer signature.delete();
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const handle = try @import("../task/callback.zig").create(label.constData().?, @ptrCast(self.object.ptr), signature.constData().?, diagnostic);
                if (handle) |pointer| {
                    const task = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer) });
                    const connection = qt.QObject.connect5(task, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1resolutionReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
                    connection.delete();
                } else self.phase = .conflict;
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = handle;
            },
            .resolvePending => {
                const result = self.resolveChoices() catch |err| blk: {
                    try self.fail(@errorName(err));
                    break :blk qt.QVariant.new24(@errorName(err));
                };
                defer result.delete();
                writeValue(Type.QString, result, args);
            },
            .ackWarning => if (self.phase == .warning) {
                self.phase = .deciding;
                self.timer.start(0);
            },
            .cancelSupportResolution => {
                if (self.phase == .supporting or self.phase == .support_choice) {
                    const discarded = try qml.invoke(self.loader.object, "discardModelsResult()", &.{});
                    discarded.delete();
                    self.phase = .idle;
                }
            },
            .dispatchPreserveSupports => {
                const result = self.preserve() catch |err| blk: {
                    try self.fail(@errorName(err));
                    break :blk qt.QVariant.new20(&.{});
                };
                defer result.delete();
                writeValue(Type.QVariantList, result, args);
            },
            .supportReturned => {
                const sender = self.object.sender();
                for (self.support_tasks.items) |*task| {
                    if (task.object.ptr == sender.ptr and task.status == null) task.status = qml.arg(ReturnStatus, args, 1).*;
                }
            },
            .resolutionReturned => {
                if (self.phase == .resolving and qml.arg(ReturnStatus, args, 1).* == .canceled) self.phase = .conflict;
            },
            .supportCompatibilityResolved => self.finishSupports() catch |err| try self.fail(@errorName(err)),
            .getSupportGenerationError => {
                const result = try self.supportError();
                defer result.delete();
                writeValue(Type.QString, result, args);
            },
            else => unreachable,
        }
    }

    fn reset(self: *Controller) void {
        self.timer.stop();
        self.owned.clear();
        self.incoming.clearRetainingCapacity();
        self.conflicts.clearRetainingCapacity();
        self.scenes.clearRetainingCapacity();
        self.needs_supports.clearRetainingCapacity();
        self.support_contexts.clearRetainingCapacity();
        self.support_tasks.clearRetainingCapacity();
        for (self.warnings.items) |value| value.delete();
        self.warnings.clearRetainingCapacity();
        self.warning_index = 0;
        self.conflict_index = 0;
        self.decisions_read = false;
        self.new_profiles_processed = false;
        self.read_task = .{ .ptr = null };
        self.phase = .idle;
    }

    fn validate(self: *Controller) !void {
        const configured = try native_context.get();
        const runner = @import("history.zig").availableRunner() orelse return error.ProjectHistoryBusy;
        const expected = [_]?*anyopaque{ configured.project_info, @ptrCast(runner.ptr), configured.settings_registry, configured.settings_api, configured.plugin_manager };
        for (expected, 0..) |pointer, index| if (self.configured[index] != pointer) return error.UnsupportedFormControllerDependency;
        if (self.configured[5] == null) return error.MissingProjectModifiedTracker;
    }

    fn begin(self: *Controller, source: qt.QUrl) !?*anyopaque {
        if (self.phase == .reading or self.phase == .resolving or self.phase == .supporting) return error.FormControllerBusy;
        try self.validate();
        self.reset();
        const copied = qt.QUrl.new2(source);
        defer copied.delete();
        self.source.swap(copied);
        self.operation_models_only = self.models_only;
        self.operation_recovery = self.recovery;
        const configured = try native_context.get();
        const Get = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
        const Pristine = *const fn (*const anyopaque) callconv(.c) bool;
        const project = configured.library.pointer(Get, registry.lifecycle.project_context)(configured.project_info);
        self.pristine = configured.library.pointer(Pristine, registry.lifecycle.project_pristine)(project);
        const pointer = try self.loader.createTask(source, true) orelse {
            try self.failLoader();
            return null;
        };
        const handle = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer) });
        self.read_task = handle;
        const connection = qt.QObject.connect5(handle, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1readReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
        connection.delete();
        self.phase = .reading;
        return pointer;
    }

    fn readDecisions(self: *Controller) !void {
        const metadata = try self.loader.resultMetadata();
        defer metadata.delete();
        var fields = metadata.toMap(allocator);
        defer freeMap(&fields);
        const has_project = fields.get("hasProject") orelse return error.FormReaderReturnedNoProject;
        if (!has_project.toBool()) return error.FormReaderReturnedNoProject;
        const count = fields.get("buildVolumeCount") orelse return error.FormReaderReturnedNoVolumes;
        if (count.toInt() <= 0) return error.FormReaderReturnedNoVolumes;
        if (fields.get("fatalErrors")) |errors| {
            const list = errors.toStringList(allocator);
            defer freeStrings(list);
            if (list.len > 0) {
                const message = try std.mem.join(allocator, "\n\n", list);
                defer allocator.free(message);
                try self.fail(message);
                return;
            }
        }
        if (!self.pristine) {
            const incoming_workspace = (fields.get("firstWorkspace") orelse return error.FormWorkspaceUnavailable).toInt();
            const info = qt.QObject{ .ptr = @ptrCast(self.configured[0]) };
            const scene_value = info.property("scene");
            defer scene_value.delete();
            const scene = try objectValue(scene_value);
            const wrapper = qt.QQmlEngine.contextForObject(self.object).engine().newQObject(scene);
            defer wrapper.delete();
            const workspace = scene.property("workspace");
            defer workspace.delete();
            const current_workspace = workspace.toInt();
            if (incoming_workspace != current_workspace) {
                if (incoming_workspace == 1) {
                    try self.failDialog("Workspace incompatibility", "The project you're trying to import was created in Dental Workspace, which isn't compatible with the currently open Standard workspace file.\n\nPlease switch to Dental Workspace, or save and close your current file, and open the desired project in Dental.");
                    return;
                }
                if (!self.operation_models_only) try self.addWarning("Workspace incompatibility", "The project you're trying to import was created in Standard Workspace, which isn't compatible with the currently open Dental workspace file.\n\nImporting the project will alter the imported content. Do you want to continue?");
            }
        }
        if (fields.get("warnings")) |warnings| {
            const list = warnings.toStringList(allocator);
            defer freeStrings(list);
            for (list) |message| try self.addWarning("Opening FORM File", message);
        }
        const incoming = try self.loader.embeddedProfiles();
        defer incoming.delete();
        const values = incoming.toList(allocator);
        defer allocator.free(values);
        for (values) |value| {
            defer value.delete();
            const profile = try self.owned.adopt(self.object, try objectValue(value));
            try self.incoming.append(allocator, profile);
            var duplicate = false;
            for (self.conflicts.items) |previous| if (sameId(previous, profile)) {
                duplicate = true;
                break;
            };
            if (duplicate) continue;
            const existing = try findProfile(profile);
            if (existing.ptr != null and try profiles.shouldCopyForImport(@ptrCast(profile.ptr), @ptrCast(existing.ptr))) try self.conflicts.append(allocator, profile);
        }
    }

    fn advanceTimer(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        self.advance() catch |err| self.fail(@errorName(err)) catch {};
    }

    fn advance(self: *Controller) !void {
        if (self.phase != .deciding) return;
        if (!self.decisions_read) {
            self.decisions_read = true;
            try self.readDecisions();
        }
        if (self.phase != .deciding) return;
        if (self.conflict_index < self.conflicts.items.len) {
            const content = try profiles.importConflictContent(@ptrCast(self.conflicts.items[self.conflict_index].ptr), self.source, @intCast(self.conflicts.items.len - self.conflict_index - 1));
            defer content.delete();
            self.phase = .conflict;
            self.emitValue(.conflictDetected, content);
            return;
        }
        if (!self.new_profiles_processed and !self.operation_models_only) {
            self.new_profiles_processed = true;
            try self.storeNewProfiles();
        }
        if (self.warning_index < self.warnings.items.len) {
            const content = self.warnings.items[self.warning_index];
            self.warning_index += 1;
            self.phase = .warning;
            self.emitValue(.warn, content);
            return;
        }
        if (self.operation_models_only and try self.checkSupports()) {
            self.phase = .support_choice;
            self.emit(.incompatibleSupportsDetected);
            return;
        }
        try self.commit();
    }

    fn resolveChoices(self: *Controller) !qt.QVariant {
        if (self.phase != .resolving) return qt.QVariant.new24("No print-setting conflict is pending");
        try self.validate();
        while (self.conflict_index < self.conflicts.items.len) {
            const incoming = self.conflicts.items[self.conflict_index];
            const existing = try findProfile(incoming);
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            var selected = incoming;
            var store = self.save_copy;
            if (self.save_copy) {
                selected = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(try profiles.copyProfileForImport(@ptrCast(incoming.ptr), diagnostic) orelse return error.ImportProfileCopyFailed) });
            } else if (existing.ptr != null) {
                const relation = try profiles.compareImportVersion(@ptrCast(incoming.ptr), @ptrCast(existing.ptr));
                store = try profiles.resolutionTakesFileVersion(self.resolution, relation);
                if (!store) selected = existing;
            }
            const id = incoming.property("id");
            defer id.delete();
            if (!try self.loader.replaceEmbeddedProfile(id.constData().?, @ptrCast(selected.ptr))) return error.ImportProfileReplacementFailed;
            if (store and !try profiles.storeImportedProfile(@ptrCast(selected.ptr), diagnostic)) {
                const message = diagnostic.toString(allocator);
                defer allocator.free(message);
                try self.addWarning("Saving Print Setting", message);
            }
            self.conflict_index += 1;
            if (!self.apply_all) break;
        }
        self.phase = .deciding;
        self.timer.start(0);
        return qt.QVariant.new24("");
    }

    fn storeNewProfiles(self: *Controller) !void {
        const current = try self.loader.embeddedProfiles();
        defer current.delete();
        const values = current.toList(allocator);
        defer allocator.free(values);
        for (values) |value| {
            defer value.delete();
            const profile = try objectValue(value);
            defer profile.delete();
            const source = profile.property("source");
            defer source.delete();
            // QmlPrintSettingSource: Formlabs=0, Custom=1 in the pinned SDK.
            if (source.toInt() != 1 or (try findProfile(profile)).ptr != null) continue;
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            if (!try profiles.storeImportedProfile(@ptrCast(profile.ptr), diagnostic)) {
                const message = diagnostic.toString(allocator);
                defer allocator.free(message);
                try self.addWarning("Saving Print Setting", message);
            }
        }
    }

    fn captureScenes(self: *Controller) !void {
        const snapshots = try self.loader.prepareModelsResult();
        defer snapshots.delete();
        const values = snapshots.toList(allocator);
        defer allocator.free(values);
        if (values.len == 0) return error.FormPreparedScenesUnavailable;
        self.scenes.clearRetainingCapacity();
        for (values) |value| {
            defer value.delete();
            try self.scenes.append(allocator, try self.owned.adopt(self.object, try objectValue(value)));
        }
    }

    fn checkSupports(self: *Controller) !bool {
        try self.captureScenes();
        const info = qt.QObject{ .ptr = @ptrCast(self.configured[0]) };
        const machine = info.property("activeMachineTypeId");
        defer machine.delete();
        const plugin = qt.QObject{ .ptr = @ptrCast(self.configured[4]) };
        const metadata = try qml.invoke(plugin, "qml_getMachineTypeMetadataWithMachineTypeId(QString)", &.{machine});
        defer metadata.delete();
        const supports = try qml.gadgetProperty(metadata, "hasSupports");
        defer supports.delete();
        const matches = try self.loader.preparedSupportSettingsMatch();
        defer matches.delete();
        const flags = matches.toList(allocator);
        defer allocator.free(flags);
        defer for (flags) |value| value.delete();
        if (flags.len != self.scenes.items.len) return error.FormSupportComparisonFailed;
        self.needs_supports.clearRetainingCapacity();
        var needed = false;
        for (self.scenes.items, flags) |scene, match| {
            const ids = sceneModelIds(scene);
            defer ids.delete();
            const list = ids.toList(allocator);
            defer allocator.free(list);
            defer for (list) |value| value.delete();
            const requires = supports.toBool() and !match.toBool() and list.len > 0;
            try self.needs_supports.append(allocator, requires);
            needed = needed or requires;
        }
        return needed;
    }

    fn preserve(self: *Controller) !qt.QVariant {
        if (self.phase != .support_choice) return qt.QVariant.new20(&.{});
        const info = qt.QObject{ .ptr = @ptrCast(self.configured[0]) };
        const setting = info.property("activePrintSetting");
        defer setting.delete();
        const profile = try objectValue(setting);
        if (!try self.loader.retargetModelsResult(@ptrCast(profile.ptr))) return error.FormRetargetingFailed;
        try self.captureScenes();
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        const knobs = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(try profiles.profileSupportKnobs(@ptrCast(profile.ptr), diagnostic) orelse return error.FormSupportKnobsUnavailable) });
        const component = qt.QQmlComponent.new7(qt.QQmlEngine.contextForObject(self.object).engine(), "SLA.UI", "QmlPreserveSupportsState");
        defer component.delete();
        if (!component.isReady()) return error.NativeSupportBackendUnavailable;
        var handles: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (handles.items) |value| value.delete();
            handles.deinit(allocator);
        }
        for (self.scenes.items, self.needs_supports.items) |scene, needed| {
            if (!needed) continue;
            const created = component.createObject2();
            if (created.ptr == null) return error.NativeSupportBackendCreationFailed;
            const backend = try self.owned.adopt(self.object, created);
            try setObjectProperty(backend, "scene", scene);
            try setObjectProperty(backend, "supportKnobs", knobs);
            const ids = sceneModelIds(scene);
            defer ids.delete();
            if (!backend.setProperty("modelIds", ids)) return error.NativeSupportModelsRejected;
            try self.support_contexts.append(allocator, .{ .scene = scene, .backend = backend });
            const generated = try qml.invoke(backend, "qml_generateSupportsFromContactLocations()", &.{});
            defer generated.delete();
            const values = generated.toList(allocator);
            defer allocator.free(values);
            for (values) |value| {
                const handle = try self.owned.adopt(self.object, try objectValue(value));
                try self.support_tasks.append(allocator, .{ .object = handle });
                const connection = qt.QObject.connect5(handle, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1supportReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
                connection.delete();
                try handles.append(allocator, value);
            }
        }
        if (handles.items.len == 0) return error.NativeSupportTasksUnavailable;
        self.phase = .supporting;
        return qt.QVariant.new20(handles.items);
    }

    fn finishSupports(self: *Controller) !void {
        if (self.phase == .supporting) {
            for (self.support_tasks.items) |task| if (task.status != .succeeded) return error.NativeSupportsNotSuccessful;
            for (self.support_contexts.items) |entry| {
                const result = try qml.invoke(entry.backend, "qml_applyNewSupports()", &.{});
                result.delete();
                const replacements = entry.backend.property("modelIdToSupports");
                defer replacements.delete();
                if (!try self.loader.applyPreparedSupports(@ptrCast(entry.scene.ptr), replacements.constData().?)) return error.FormSupportReplacementFailed;
            }
        } else if (self.phase == .support_choice) {
            for (self.scenes.items, self.needs_supports.items) |scene, needed| {
                if (!needed) continue;
                const ids = sceneModelIds(scene);
                defer ids.delete();
                const list = ids.toList(allocator);
                defer allocator.free(list);
                defer for (list) |value| value.delete();
                var map: std.array_hash_map.String(qt.QVariant) = .{};
                defer freeMap(&map);
                for (list) |id| try map.put(allocator, id.toString(allocator), qt.QVariant.new());
                const replacements = qt.QVariant.new22(allocator, map);
                defer replacements.delete();
                if (!try self.loader.applyPreparedSupports(@ptrCast(scene.ptr), replacements.constData().?)) return error.FormSupportRemovalFailed;
            }
        } else return;
        try self.commit();
    }

    fn commit(self: *Controller) !void {
        try self.validate();
        const applied = if (self.operation_models_only) try self.loader.importModelsResult() else try self.loader.importResult();
        if (!applied) {
            try self.failLoader();
            return;
        }
        if (!self.operation_models_only and self.pristine) {
            const tracker = qt.QObject{ .ptr = @ptrCast(self.configured[5]) };
            if (!self.operation_recovery) {
                const url = qml.variant(Type.QUrl, @ptrCast(self.source.ptr));
                defer url.delete();
                if (!tracker.setProperty("projectUrl", url)) return error.ProjectUrlRejected;
            }
            const history = qt.QObject{ .ptr = @ptrCast(self.configured[1]) };
            const cleared = try qml.invoke(history, "clear()", &.{});
            cleared.delete();
            if (!self.operation_recovery) {
                const tracked = try qml.invoke(tracker, "resetProjectTracking()", &.{});
                tracked.delete();
            }
        }
        self.phase = .done;
        self.emit(.succeeded);
    }

    fn supportError(self: *Controller) !qt.QVariant {
        for (self.support_contexts.items) |entry| {
            const future = entry.backend.property("futureErrorString");
            defer future.delete();
            const object = objectValue(future) catch continue;
            const text = object.property("data");
            const message = text.toString(allocator);
            defer allocator.free(message);
            if (message.len > 0) return text;
            text.delete();
        }
        return qt.QVariant.new24("");
    }

    fn addWarning(self: *Controller, title: []const u8, message: []const u8) !void {
        const value = try dialog(title, message);
        errdefer value.delete();
        try self.warnings.append(allocator, value);
    }
    fn failLoader(self: *Controller) !void {
        const message = self.loader.message.toString(allocator);
        defer allocator.free(message);
        try self.fail(if (message.len > 0) message else "The FORM project could not be imported");
    }
    fn fail(self: *Controller, message: []const u8) !void {
        try self.failDialog("Opening FORM File", message);
    }
    fn failDialog(self: *Controller, title: []const u8, message: []const u8) !void {
        self.phase = .failed;
        const value = try dialog(title, message);
        defer value.delete();
        self.emitValue(.@"error", value);
    }
    fn emit(self: *Controller, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }
    fn emitValue(self: *Controller, method: Method, value: qt.QVariant) void {
        var args = [_]?*anyopaque{ null, @ptrCast(value.ptr) };
        Object.emit(self.object, @intFromEnum(method), &args);
    }
};

fn objectValue(value: qt.QVariant) !qt.QObject {
    if (value.constData() == null) return error.NativeQObjectUnavailable;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.NativeQObjectUnavailable;
    return .{ .ptr = @ptrCast(pointer) };
}

fn sceneModelIds(scene: qt.QObject) qt.QVariant {
    const value = scene.property("haveSupportsModelIds");
    defer value.delete();
    // This SDK property returns a JS array, whereas the preservation backend
    // accepts QVariantList. Let Qt perform the same conversion QML normally does.
    return (qt.QJSValue{ .ptr = @ptrCast(value.data()) }).toVariant();
}
fn findProfile(profile: qt.QObject) !qt.QObject {
    const id = profile.property("id");
    defer id.delete();
    const text = id.toString(allocator);
    defer allocator.free(text);
    const argument = qt.QVariant.new24(text);
    defer argument.delete();
    return profiles.findProfile(argument) catch |err| if (err == error.PresetPrintSettingUnavailable) qt.QObject{ .ptr = null } else err;
}
fn sameId(first: qt.QObject, second: qt.QObject) bool {
    const a = first.property("id");
    defer a.delete();
    const b = second.property("id");
    defer b.delete();
    const text_a = a.toString(allocator);
    defer allocator.free(text_a);
    const text_b = b.toString(allocator);
    defer allocator.free(text_b);
    return std.mem.eql(u8, text_a, text_b);
}
fn setObjectProperty(object: qt.QObject, name: [:0]const u8, value: qt.QObject) !void {
    const meta = object.metaObject();
    const index = meta.indexOfProperty(name);
    if (index < 0) return error.NativeQtPropertyUnavailable;
    const property = meta.property(index);
    defer property.delete();
    const type_value = property.metaType();
    defer type_value.delete();
    var pointer: ?*anyopaque = @ptrCast(value.ptr);
    const variant = qt.QVariant.new44(type_value, @ptrCast(&pointer));
    defer variant.delete();
    if (!property.write(object, variant)) return error.NativeQtPropertyWriteFailed;
}
fn dialog(title: []const u8, message: []const u8) !qt.QVariant {
    var map: std.array_hash_map.String(qt.QVariant) = .{};
    defer {
        for (map.values()) |value| value.delete();
        map.deinit(allocator);
    }
    try map.put(allocator, "title", qt.QVariant.new24(title));
    try map.put(allocator, "message", qt.QVariant.new24(message));
    return qt.QVariant.new22(allocator, map);
}
fn freeMap(map: *std.array_hash_map.String(qt.QVariant)) void {
    for (map.keys()) |key| allocator.free(key);
    for (map.values()) |value| value.delete();
    map.deinit(allocator);
}
fn freeStrings(list: []const []const u8) void {
    for (list) |text| allocator.free(text);
    allocator.free(list);
}
fn writeValue(type_id: i32, value: qt.QVariant, args: qml.Args) void {
    if (args[0]) |destination| {
        qt.QMetaType.destruct(type_id, destination);
        _ = qt.QMetaType.construct(type_id, destination, value.constData());
    }
}
