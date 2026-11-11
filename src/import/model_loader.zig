//! SDK mesh-reader and post-processing tasks for the desktop import controller.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Loader);
const LoadSource = union(enum) { file: qt.QUrl, files: qt.QVariant };
pub const Tessellation = struct {
    chordal_um: f64 = 10,
    angle_deg: f64 = 5,

    pub fn isValid(self: Tessellation) bool {
        return std.math.isFinite(self.chordal_um) and std.math.isFinite(self.angle_deg) and self.chordal_um > 0 and self.angle_deg > 0;
    }
};
pub const FailedModels = enum { reject_failed, skip_failed };
/// Tags are the QML enumerator keys; QML may pass any integer.
pub const ReadPhase = enum(c_int) { Repair, PostProcess, Assemble, ScaleSmall, ScaleLarge, _ };
const MethodContract = struct {
    signature: []const u8,
    result: []const u8 = "QObject*",
    kind: enum { method, signal, slot } = .method,
};
// One declaration determines both Qt's method order and named dispatch IDs.
const methods = .{
    .errorChanged = MethodContract{ .signature = "errorChanged()", .kind = .signal },
    .createTask = MethodContract{ .signature = "createTask(QUrl)" },
    .createReadTask = MethodContract{ .signature = "createReadTask(QUrl)" },
    .taskReturned = MethodContract{ .signature = "taskReturned(PreForm::Task::I_Task::ReturnStatus)", .kind = .slot },
    .readMetadata = MethodContract{ .signature = "readMetadata()", .result = "QVariantList" },
    .resultScene = MethodContract{ .signature = "resultScene()" },
    .resultMetadata = MethodContract{ .signature = "resultMetadata()", .result = "QVariantMap" },
    .processReadResult = MethodContract{ .signature = "processReadResult(bool)" },
    .processReadResultInches = MethodContract{ .signature = "processReadResult(bool,bool)" },
    .createReadPhase = MethodContract{ .signature = "createReadPhase(int)" },
    .prepareReadResult = MethodContract{ .signature = "prepareReadResult()", .result = "bool" },
    .createTaskTessellated = MethodContract{ .signature = "createTask(QUrl,double,double)" },
    .createReadTaskTessellated = MethodContract{ .signature = "createReadTask(QUrl,double,double)" },
    .createTaskSplit = MethodContract{ .signature = "createTask(QUrl,double,double,bool)" },
    .createReadTaskSplit = MethodContract{ .signature = "createReadTask(QUrl,double,double,bool)" },
};
const Method = std.meta.FieldEnum(@TypeOf(methods));
pub const ImportOptions = struct {
    tessellation: Tessellation = .{},
    split_models: bool = true,
};
const CommitPlacement = struct { preserve_layout: bool, group_name: ?qt.QVariant = null };
pub const ImportPlacement = union(enum) {
    unplaced,
    commit: CommitPlacement,
};
extern fn preform_make_model_load_task(usize, *anyopaque, *const anyopaque, *const anyopaque, *const anyopaque, usize, bool, f64, f64, bool, *?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_make_model_read_batch(usize, *anyopaque, *const anyopaque, *const anyopaque, *const anyopaque, usize, f64, f64, bool, *?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_destroy_model_load(*anyopaque) callconv(.c) void;
extern fn preform_model_load_handle(*const anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_load_error(*const anyopaque, ReturnStatus, *anyopaque) callconv(.c) c_int;
extern fn preform_model_read_metadata(*const anyopaque, ReturnStatus, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_model_result_scene(*const anyopaque, ReturnStatus, ?*const anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_import_scene(*anyopaque, ReturnStatus, bool, bool, ?*const anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_result_metadata(*const anyopaque, ReturnStatus, *anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_process_model_read(*anyopaque, ReturnStatus, bool, bool, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_read_phase(*anyopaque, ReturnStatus, ReadPhase, bool, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_prepare_model_read_result(*anyopaque, ReturnStatus, *anyopaque) callconv(.c) bool;

pub const Loader = struct {
    object: qt.QObject,
    operation: ?*anyopaque = null,
    status: ReturnStatus = .initial,
    busy: bool = false,
    message: qt.QVariant,

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "ModelLoader");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const phases = builder.addEnumerator("ReadPhase");
        defer phases.delete();
        inline for (std.meta.fields(ReadPhase)) |field| _ = phases.addKey(field.name, field.value);
        inline for (std.meta.fields(@TypeOf(methods))) |field| {
            const contract = @field(methods, field.name);
            const method = switch (contract.kind) {
                .signal => builder.addSignal(contract.signature),
                .slot => builder.addSlot(contract.signature),
                .method => builder.addMethod2(contract.signature, contract.result),
            };
            if (contract.kind == .slot) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        const property = builder.addProperty32("error", "QString", @intFromEnum(Method.errorChanged));
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
    }

    pub fn init(object: qt.QObject) !*Loader {
        const self = try allocator.create(Loader);
        self.* = .{ .object = object, .message = qt.QVariant.new24("") };
        return self;
    }

    pub fn deinit(self: *Loader) void {
        if (self.operation) |operation| preform_destroy_model_load(operation);
        self.message.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Loader, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (self.status == .failed or self.status == .canceled) {
                if (self.operation) |operation| {
                    const diagnostic = qt.QVariant.new24("");
                    defer diagnostic.delete();
                    _ = preform_model_load_error(operation, self.status, diagnostic.data().?);
                    self.setMessage(diagnostic);
                }
            }
            if (args[0]) |destination| {
                qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, destination);
                _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, destination, self.message.constData());
            }
            return;
        }
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        if (index < 0 or index >= std.meta.fields(Method).len) return error.InvalidModelLoaderMethod;
        const method: Method = @enumFromInt(index);
        switch (method) {
            .errorChanged => {},
            .createTask, .createReadTask => returnObject(args, try self.createTask(.{ .ptr = @ptrCast(args[1].?) }, method == .createReadTask)),
            .createTaskTessellated, .createReadTaskTessellated, .createTaskSplit, .createReadTaskSplit => {
                const raw = method == .createReadTaskTessellated or method == .createReadTaskSplit;
                const explicit_split = method == .createTaskSplit or method == .createReadTaskSplit;
                returnObject(args, try self.createLoad(.{ .file = .{ .ptr = @ptrCast(args[1].?) } }, raw, .{
                    .tessellation = .{ .chordal_um = qml.arg(f64, args, 2).*, .angle_deg = qml.arg(f64, args, 3).* },
                    .split_models = !explicit_split or qml.arg(bool, args, 4).*,
                }));
            },
            .taskReturned => {
                const operation = self.operation orelse return;
                if (self.status.isTerminal() or preform_model_load_handle(operation) != @as(?*anyopaque, @ptrCast(self.object.sender().ptr))) return;
                const status = qml.arg(ReturnStatus, args, 1).*;
                if (status.isTerminal()) {
                    self.status = status;
                    const diagnostic = qt.QVariant.new24("");
                    defer diagnostic.delete();
                    _ = preform_model_load_error(operation, status, diagnostic.data().?);
                    self.setMessage(diagnostic);
                }
            },
            .readMetadata, .resultMetadata => {
                const raw = method == .readMetadata;
                const result = self.metadata(raw);
                defer result.delete();
                if (args[0]) |destination| {
                    const type_id = if (raw) qt.qmetatype_enums.Type.QVariantList else qt.qmetatype_enums.Type.QVariantMap;
                    qt.QMetaType.destruct(type_id, destination);
                    _ = qt.QMetaType.construct(type_id, destination, result.constData());
                }
            },
            .resultScene => returnObject(args, self.resultScene()),
            .processReadResult, .processReadResultInches => returnObject(args, self.processReadResult(qml.arg(bool, args, 1).*, method == .processReadResultInches and qml.arg(bool, args, 2).*)),
            .createReadPhase => returnObject(args, self.createReadPhase(qml.arg(ReadPhase, args, 1).*, .reject_failed)),
            .prepareReadResult => {
                const prepared = self.prepareReadResult();
                if (args[0] != null) qml.arg(bool, args, 0).* = prepared;
            },
        }
    }

    pub fn createTask(self: *Loader, source: qt.QUrl, raw: bool) !?*anyopaque {
        return self.createLoad(.{ .file = source }, raw, .{});
    }

    pub fn createReadFiles(self: *Loader, sources: qt.QVariant, options: ImportOptions) !?*anyopaque {
        const files = sources.toList(allocator);
        defer allocator.free(files);
        defer for (files) |file| file.delete();
        if (files.len == 0) return error.EmptyModelFileList;
        if (files.len == 1) {
            const source = files[0].toUrl();
            defer source.delete();
            return self.createLoad(.{ .file = source }, true, options);
        }
        return self.createLoad(.{ .files = sources }, true, options);
    }

    fn createLoad(self: *Loader, source: LoadSource, raw: bool, options: ImportOptions) !?*anyopaque {
        if (self.busy) return null;
        if (self.operation) |operation| {
            if (!self.status.isTerminal() and preform_model_load_handle(operation) != null) return null;
            self.operation = null;
            preform_destroy_model_load(operation);
        }
        self.busy = true;
        defer self.busy = false;
        const configured = try native_context.get();
        const library = configured.library;
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const scene = info.property("scene");
        defer scene.delete();
        const knobs = info.property("activeKnobs");
        defer knobs.delete();
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        var handle: ?*anyopaque = null;
        self.status = .initial;
        const tessellation = options.tessellation;
        self.operation = switch (source) {
            .files => |files| preform_make_model_read_batch(library.base, configured.api, files.constData().?, objectPointer(scene), objectPointer(knobs), registry.objects.material_provider.size, tessellation.chordal_um, tessellation.angle_deg, options.split_models, &handle, diagnostic.data().?),
            .file => |file| preform_make_model_load_task(library.base, configured.api, @ptrCast(file.ptr), objectPointer(scene), objectPointer(knobs), registry.objects.material_provider.size, raw, tessellation.chordal_um, tessellation.angle_deg, options.split_models, &handle, diagnostic.data().?),
        };
        self.setMessage(diagnostic);
        self.adoptHandle(handle);
        return handle;
    }

    pub fn metadata(self: *Loader, raw: bool) qt.QVariant {
        const meta = qt.QMetaType.new4(if (raw) qt.qmetatype_enums.Type.QVariantList else qt.qmetatype_enums.Type.QVariantMap);
        defer meta.delete();
        const result = qt.QVariant.new2(meta);
        if (self.busy) return result;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("No model-loading task is available");
        defer diagnostic.delete();
        if (self.operation) |operation| {
            if (raw) _ = preform_model_read_metadata(operation, self.status, result.data().?, diagnostic.data().?) else _ = preform_model_result_metadata(operation, self.status, result.data().?, diagnostic.data().?);
        }
        self.setMessage(diagnostic);
        return result;
    }

    pub fn processReadResult(self: *Loader, repair: bool, inches: bool) ?*anyopaque {
        if (self.busy) return null;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("No model-reader result is available");
        defer diagnostic.delete();
        const handle = if (self.operation) |operation| preform_process_model_read(operation, self.status, repair, inches, diagnostic.data().?) else null;
        self.adoptHandle(handle);
        self.setMessage(diagnostic);
        return handle;
    }

    pub fn createReadPhase(self: *Loader, phase: ReadPhase, failed_models: FailedModels) ?*anyopaque {
        if (self.busy) return null;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("No model-reader result is available");
        defer diagnostic.delete();
        const handle = if (self.operation) |operation| preform_model_read_phase(operation, self.status, phase, failed_models == .skip_failed, diagnostic.data().?) else null;
        self.adoptHandle(handle);
        self.setMessage(diagnostic);
        return handle;
    }

    pub fn prepareReadResult(self: *Loader) bool {
        if (self.busy) return false;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("No model-reader result is available");
        defer diagnostic.delete();
        const result = if (self.operation) |operation| preform_prepare_model_read_result(operation, self.status, diagnostic.data().?) else false;
        self.setMessage(diagnostic);
        return result;
    }

    fn adoptHandle(self: *Loader, handle: ?*anyopaque) void {
        if (handle) |pointer| {
            self.status = .initial;
            const object = qt.QObject{ .ptr = @ptrCast(pointer) };
            qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            const connection = qt.QObject.connect5(object, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1taskReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
            connection.delete();
        }
    }

    pub fn resultScene(self: *Loader) ?*anyopaque {
        return self.resultSceneWithGroup(null);
    }

    pub fn resultSceneWithGroup(self: *Loader, name: ?qt.QVariant) ?*anyopaque {
        if (self.busy) return null;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("No model-loading task is available");
        defer diagnostic.delete();
        const scene = if (self.operation) |operation| preform_model_result_scene(operation, self.status, if (name) |value| value.constData() else null, diagnostic.data().?) else null;
        self.setMessage(diagnostic);
        if (scene) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return scene;
    }

    pub fn importScene(self: *Loader, placement: ImportPlacement) ?*anyopaque {
        if (self.busy) return null;
        self.busy = true;
        defer self.busy = false;
        const diagnostic = qt.QVariant.new24("ImportedSceneUnavailable");
        defer diagnostic.delete();
        const commit: ?CommitPlacement = switch (placement) {
            .unplaced => null,
            .commit => |options| options,
        };
        const scene = if (self.operation) |operation| preform_model_import_scene(operation, self.status, commit != null, if (commit) |options| options.preserve_layout else false, if (commit) |options| if (options.group_name) |name| name.constData() else null else null, diagnostic.data().?) else null;
        self.setMessage(diagnostic);
        if (scene) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return scene;
    }

    fn setMessage(self: *Loader, value: qt.QVariant) void {
        const previous = self.message.toString(allocator);
        defer allocator.free(previous);
        const next = value.toString(allocator);
        defer allocator.free(next);
        if (std.mem.eql(u8, previous, next)) return;
        const copy = qml.variant(qt.qmetatype_enums.Type.QString, value.constData().?);
        defer copy.delete();
        self.message.swap(copy);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.errorChanged), &args);
    }
};

/// Hand a new native object to its QML caller, or delete it when Qt discards the result.
fn returnObject(args: qml.Args, object: ?*anyopaque) void {
    if (qml.result(?*anyopaque, args)) |destination| {
        destination.* = object;
    } else if (object) |pointer| (qt.QObject{ .ptr = @ptrCast(pointer) }).delete();
}

fn objectPointer(value: qt.QVariant) *const anyopaque {
    return @as(*const *const anyopaque, @ptrCast(@alignCast(value.constData().?))).*;
}
