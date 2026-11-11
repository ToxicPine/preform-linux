//! Native FORM task ownership and one-shot application of completed projects.
//! Desktop conflict resolution, history, and tracking belong to the controller.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Loader);
extern fn preform_make_project_load_task(usize, *anyopaque, *const anyopaque, bool, *?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_destroy_project_load(*anyopaque) callconv(.c) void;
extern fn preform_project_load_handle(*const anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_project_load_error(*const anyopaque, ReturnStatus, *anyopaque) callconv(.c) c_int;
extern fn preform_apply_project_load(usize, *anyopaque, *anyopaque, *anyopaque, ReturnStatus, *anyopaque) callconv(.c) c_int;
extern fn preform_describe_form_result(*const anyopaque, ReturnStatus, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_import_form_result(*anyopaque, *anyopaque, ReturnStatus, bool, *anyopaque) callconv(.c) c_int;
extern fn preform_import_form_models(*anyopaque, *anyopaque, *anyopaque, *anyopaque, *anyopaque, *anyopaque, ReturnStatus, *anyopaque) callconv(.c) c_int;
extern fn preform_form_embedded_profiles(*const anyopaque, ReturnStatus, *const anyopaque, *const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_replace_form_profile(*anyopaque, ReturnStatus, *const anyopaque, *const anyopaque, ?*const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_prepare_form_models(*anyopaque, *const anyopaque, *const anyopaque, *const anyopaque, ReturnStatus, usize, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_apply_prepared_supports(*anyopaque, ReturnStatus, ?*anyopaque, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_discard_form_models(*anyopaque) callconv(.c) void;
extern fn preform_retarget_form_models(*anyopaque, ReturnStatus, ?*const anyopaque, *const anyopaque, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_prepared_support_settings_match(*const anyopaque, ReturnStatus, *const anyopaque, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_prepare_form_merge(*anyopaque, ReturnStatus, *const anyopaque, c_int, *const anyopaque, usize, *?*anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_form_scene_with_supports(*anyopaque, ReturnStatus, ?*const anyopaque, *const anyopaque, usize, *?*anyopaque, *anyopaque) callconv(.c) c_int;

pub const Loader = struct {
    object: qt.QObject,
    operation: ?*anyopaque = null,
    // TaskHandle releases its source before other completion receivers run.
    // Retain the first terminal signal argument; its getter can report Canceled
    // after a successful completion, and the source status can still be pending.
    status: ReturnStatus = .initial,
    applying: bool = false,
    message: qt.QVariant,

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "ProjectLoader");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("errorChanged()");
        signal.delete();
        const property = builder.addProperty32("error", "QString", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
        inline for (.{ .{ "createTask(QUrl)", "QObject*" }, .{ "applyResult()", "bool" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        const finished = builder.addSlot("taskReturned(PreForm::Task::I_Task::ReturnStatus)");
        finished.setAccess(0);
        finished.delete();
        inline for (.{ .{ "createImportTask(QUrl)", "QObject*" }, .{ "importResult()", "bool" }, .{ "resultMetadata()", "QVariantMap" }, .{ "embeddedProfiles()", "QVariantList" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        const replace = builder.addMethod2("replaceEmbeddedProfile(QUuid,QObject*)", "bool");
        replace.delete();
        const models = builder.addMethod2("importModelsResult()", "bool");
        models.delete();
        inline for (.{ .{ "prepareModelsResult()", "QVariantList" }, .{ "applyPreparedSupports(QObject*,QVariantMap)", "bool" }, .{ "discardModelsResult()", "void" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        const retarget = builder.addMethod2("retargetModelsResult(QObject*)", "bool");
        retarget.delete();
        const compatible = builder.addMethod2("preparedSupportSettingsMatch()", "QVariantList");
        compatible.delete();
        const merged = builder.addMethod2("mergedModelsScene()", "QObject*");
        merged.delete();
        const supported = builder.addMethod2("sceneWithSupports(QObject*,QVariantMap)", "QObject*");
        supported.delete();
    }

    pub fn init(object: qt.QObject) !*Loader {
        const self = try allocator.create(Loader);
        self.* = .{ .object = object, .message = qt.QVariant.new24("") };
        return self;
    }

    pub fn deinit(self: *Loader) void {
        if (self.operation) |operation| {
            self.operation = null;
            preform_destroy_project_load(operation);
        }
        self.message.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Loader, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (self.status == .failed or self.status == .canceled) try self.refreshError();
            if (args[0]) |destination| {
                qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, destination);
                _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, destination, self.message.constData());
            }
            return;
        }
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod or index == 0) return;
        if (index == 1 or index == 4) {
            const handle = try self.createTask(.{ .ptr = @ptrCast(args[1].?) }, index == 4);
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = handle else if (handle) |value| (qt.QObject{ .ptr = @ptrCast(value) }).delete();
        } else if (index == 2) {
            const result = try self.applyResult();
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 3) {
            const operation = self.operation orelse return;
            const sender = self.object.sender();
            if (sender.ptr == null or preform_project_load_handle(operation) != @as(?*anyopaque, @ptrCast(sender.ptr)) or self.status.isTerminal()) return;
            const status = qml.arg(ReturnStatus, args, 1).*;
            if (!status.isTerminal()) return;
            self.status = status;
            try self.refreshError();
        } else if (index == 5) {
            const result = try self.importResult();
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 8) {
            const result = try self.replaceEmbeddedProfile(args[1].?, qml.arg(?*const anyopaque, args, 2).*);
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 9) {
            const result = try self.importModelsResult();
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 11) {
            const result = try self.applyPreparedSupports(qml.arg(?*anyopaque, args, 1).*, args[2].?);
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 12) {
            if (!self.applying) {
                if (self.operation) |operation| preform_discard_form_models(operation);
            }
        } else if (index == 13) {
            const result = try self.retargetModelsResult(qml.arg(?*const anyopaque, args, 1).*);
            if (args[0] != null) qml.arg(bool, args, 0).* = result;
        } else if (index == 15) {
            const pointer = try self.mergedModelsScene();
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = pointer else if (pointer) |value| (qt.QObject{ .ptr = @ptrCast(value) }).delete();
        } else if (index == 16) {
            const pointer = self.sceneWithSupports(qml.arg(?*const anyopaque, args, 1).*, args[2].?);
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = pointer else if (pointer) |value| (qt.QObject{ .ptr = @ptrCast(value) }).delete();
        } else {
            std.debug.assert(index == 6 or index == 7 or index == 10 or index == 14);
            const type_id = if (index == 6) qt.qmetatype_enums.Type.QVariantMap else qt.qmetatype_enums.Type.QVariantList;
            const result = switch (index) {
                6 => try self.resultMetadata(),
                7 => try self.embeddedProfiles(),
                10 => try self.prepareModelsResult(),
                else => try self.preparedSupportSettingsMatch(),
            };
            defer result.delete();
            if (args[0]) |destination| {
                qt.QMetaType.destruct(type_id, destination);
                _ = qt.QMetaType.construct(type_id, destination, result.constData());
            } else if (index == 7 or index == 10) {
                const values = result.toList(allocator);
                defer allocator.free(values);
                for (values) |value| {
                    defer value.delete();
                    const pointer = @as(*const *anyopaque, @ptrCast(@alignCast(value.constData().?))).*;
                    (qt.QObject{ .ptr = @ptrCast(pointer) }).delete();
                }
            }
        }
    }

    pub fn createTask(self: *Loader, source: qt.QUrl, raw: bool) !?*anyopaque {
        const configured = try native_context.get();
        if (self.applying) {
            self.reject("A FORM project is being applied");
            return null;
        }
        if (self.operation) |operation| {
            if (!self.status.isTerminal() and preform_project_load_handle(operation) != null) {
                self.reject("A FORM project task is still pending");
                return null;
            }
            self.operation = null;
            preform_destroy_project_load(operation);
        }
        const library = configured.library;
        const message = qt.QVariant.new24("");
        defer message.delete();
        var handle: ?*anyopaque = null;
        const operation = preform_make_project_load_task(library.base, configured.api, @ptrCast(source.ptr), raw, &handle, message.data().?);
        self.setMessage(message);
        const pending = operation orelse return null;
        errdefer preform_destroy_project_load(pending);
        const object = qt.QObject{ .ptr = @ptrCast(handle.?) };
        errdefer object.delete();
        if (object.metaObject().indexOfSignal("returning(PreForm::Task::I_Task::ReturnStatus)") < 0)
            return error.ProjectLoadStatusConnectionFailed;
        const connection = qt.QObject.connect5(object, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1taskReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
        connection.delete();
        self.operation = pending;
        self.status = .initial;
        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return handle;
    }

    pub fn applyResult(self: *Loader) !bool {
        const configured = try native_context.get();
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const message = qt.QVariant.new24("No FORM project task is available");
        defer message.delete();
        self.applying = true;
        const result = if (self.operation) |operation| preform_apply_project_load(configured.library.base, operation, configured.scene_manager, configured.project_info, self.status, message.data().?) else 0;
        self.applying = false;
        self.setMessage(message);
        return result == 1;
    }

    pub fn importResult(self: *Loader) !bool {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const runner = @import("history.zig").availableRunner() orelse {
            self.reject("Project command history is unavailable or busy");
            return false;
        };
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        const allow_outside = self.importPositioning() catch |err| {
            self.applying = false;
            self.reject(@errorName(err));
            return false;
        };
        const result = if (self.operation) |operation| preform_import_form_result(operation, @ptrCast(runner.ptr), self.status, allow_outside, message.data().?) else 0;
        self.applying = false;
        self.setMessage(message);
        return result == 1;
    }

    pub fn importModelsResult(self: *Loader) !bool {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const runner = @import("history.zig").availableRunner() orelse {
            self.reject("Project command history is unavailable or busy");
            return false;
        };
        const configured = try native_context.get();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        const result = if (self.operation) |operation| preform_import_form_models(operation, @ptrCast(runner.ptr), configured.project_info, configured.settings_api, configured.settings_registry, configured.plugin_manager, self.status, message.data().?) else 0;
        self.setMessage(message);
        return result == 1;
    }

    /// Independent snapshots also identify the pending volume for support edits.
    /// Editing a volume invalidates its older tokens; discard, profile changes,
    /// a new operation, and commit invalidate all tokens without deleting snapshots.
    pub fn prepareModelsResult(self: *Loader) !qt.QVariant {
        const configured = try native_context.get();
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
        defer meta.delete();
        const result = qt.QVariant.new2(meta);
        errdefer result.delete();
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return result;
        }
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        if (self.operation) |operation| _ = preform_prepare_form_models(operation, configured.settings_api, configured.settings_registry, configured.plugin_manager, self.status, registry.objects.qml_scene.size, result.data().?, message.data().?);
        const values = result.toList(allocator);
        defer allocator.free(values);
        for (values) |value| {
            defer value.delete();
            const pointer = @as(*const *anyopaque, @ptrCast(@alignCast(value.constData().?))).*;
            qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        }
        self.setMessage(message);
        return result;
    }

    pub fn applyPreparedSupports(self: *Loader, snapshot: ?*anyopaque, supports: *const anyopaque) !bool {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        const result = if (self.operation) |operation| preform_apply_prepared_supports(operation, self.status, snapshot, supports, message.data().?) else 0;
        self.setMessage(message);
        return result == 1;
    }

    /// Apply the target's settings to a private context before regenerating
    /// supports. Successful retargeting invalidates all previous scene tokens.
    pub fn retargetModelsResult(self: *Loader, profile: ?*const anyopaque) !bool {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const configured = try native_context.get();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        const result = if (self.operation) |operation| preform_retarget_form_models(operation, self.status, profile, configured.settings_api, configured.settings_registry, message.data().?) else 0;
        self.setMessage(message);
        return result == 1;
    }

    pub fn preparedSupportSettingsMatch(self: *Loader) !qt.QVariant {
        const configured = try native_context.get();
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
        defer meta.delete();
        const result = qt.QVariant.new2(meta);
        errdefer result.delete();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        const GetProject = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
        const project = configured.library.pointer(GetProject, registry.lifecycle.project_context)(configured.project_info);
        if (self.operation) |operation| _ = preform_prepared_support_settings_match(operation, self.status, project, result.data().?, message.data().?);
        self.setMessage(message);
        return result;
    }

    /// The caller owns an independent native scene. Neither the live project
    /// nor the pending source is changed or consumed by this preflight merge.
    pub fn mergedModelsScene(self: *Loader) !?*anyopaque {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return null;
        }
        const configured = try native_context.get();
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const active = info.property("activeBuildVolumeIndex");
        defer active.delete();
        const Get = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
        const project = configured.library.pointer(Get, registry.lifecycle.project_context)(configured.project_info);
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        var result: ?*anyopaque = null;
        if (self.operation) |operation| _ = preform_prepare_form_merge(operation, self.status, project, active.toInt(), configured.plugin_manager, registry.objects.qml_scene.size, &result, message.data().?);
        self.setMessage(message);
        if (result) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return result;
    }

    /// Return a private scene with resolved supports, retaining model IDs and
    /// leaving the pending import and the live project untouched.
    pub fn sceneWithSupports(self: *Loader, snapshot: ?*const anyopaque, supports: *const anyopaque) ?*anyopaque {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return null;
        }
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        defer self.applying = false;
        var result: ?*anyopaque = null;
        if (self.operation) |operation| _ = preform_form_scene_with_supports(operation, self.status, snapshot, supports, registry.objects.qml_scene.size, &result, message.data().?);
        self.setMessage(message);
        if (result) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return result;
    }

    fn importPositioning(self: *Loader) !bool {
        if (self.operation == null or self.status != .succeeded) return false;
        const configured = try native_context.get();
        const GetProject = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
        const Pristine = *const fn (*const anyopaque) callconv(.c) bool;
        const project = configured.library.pointer(GetProject, registry.lifecycle.project_context)(configured.project_info);
        var incoming_workspace: ?i32 = null;
        if (configured.library.pointer(Pristine, registry.lifecycle.project_pristine)(project)) {
            const metadata = try self.resultMetadata();
            defer metadata.delete();
            var fields = metadata.toMap(allocator);
            defer {
                for (fields.keys()) |key| allocator.free(key);
                for (fields.values()) |value| value.delete();
                fields.deinit(allocator);
            }
            if (fields.get("firstWorkspace")) |value| incoming_workspace = value.toInt();
        }
        return @import("../import/preferences.zig").allowModelsOutsideBuild(incoming_workspace);
    }

    pub fn resultMetadata(self: *Loader) !qt.QVariant {
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
        defer meta.delete();
        const result = qt.QVariant.new2(meta);
        errdefer result.delete();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        if (self.operation) |operation| _ = preform_describe_form_result(operation, self.status, result.data().?, message.data().?);
        self.setMessage(message);
        return result;
    }

    /// Returns fresh wrappers; callers outside QML must own or delete them.
    pub fn embeddedProfiles(self: *Loader) !qt.QVariant {
        const configured = try native_context.get();
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
        defer meta.delete();
        const result = qt.QVariant.new2(meta);
        errdefer result.delete();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        if (self.operation) |operation| _ = preform_form_embedded_profiles(operation, self.status, configured.scene_manager, configured.settings_api, result.data().?, message.data().?);
        const values = result.toList(allocator);
        defer allocator.free(values);
        for (values) |value| {
            defer value.delete();
            const pointer = @as(*const *anyopaque, @ptrCast(@alignCast(value.constData().?))).*;
            qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        }
        self.setMessage(message);
        return result;
    }

    pub fn replaceEmbeddedProfile(self: *Loader, id: *const anyopaque, profile: ?*const anyopaque) !bool {
        if (self.applying) {
            self.reject("A FORM project is already being applied");
            return false;
        }
        const configured = try native_context.get();
        const message = qt.QVariant.new24("No raw FORM task is available");
        defer message.delete();
        self.applying = true;
        const result = if (self.operation) |operation| preform_replace_form_profile(operation, self.status, configured.settings_api, id, profile, message.data().?) else 0;
        self.applying = false;
        self.setMessage(message);
        return result == 1;
    }

    fn reject(self: *Loader, text: []const u8) void {
        const message = qt.QVariant.new24(text);
        defer message.delete();
        self.setMessage(message);
    }

    fn refreshError(self: *Loader) !void {
        const operation = self.operation orelse return;
        const message = qt.QVariant.new24("");
        defer message.delete();
        const status = preform_project_load_error(operation, self.status, message.data().?);
        self.setMessage(message);
        if (status < 0) return error.ProjectLoadErrorReadFailed;
    }

    fn setMessage(self: *Loader, value: qt.QVariant) void {
        const previous = self.message.toString(allocator);
        defer allocator.free(previous);
        const next = value.toString(allocator);
        defer allocator.free(next);
        if (std.mem.eql(u8, previous, next)) return;
        self.message.swap(value);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
};
