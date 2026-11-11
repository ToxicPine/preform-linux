//! Model replacement and support placement through the SDK's original task.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Placement);
const Id = extern struct { data1: u32, data2: u16, data3: u16, data4: [8]u8 };
extern fn preform_create_model_replace(usize, *const anyopaque, *const anyopaque, [*]const Id, usize, *const anyopaque, *?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_destroy_model_replace(*anyopaque) callconv(.c) void;
extern fn preform_model_replace_handle(*const anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_model_replace_error(*const anyopaque, ReturnStatus, *anyopaque) callconv(.c) void;
extern fn preform_model_replace_warning(*const anyopaque, ReturnStatus) callconv(.c) c_int;
extern fn preform_model_replace_scene(usize, ?*const anyopaque, ReturnStatus, usize, *anyopaque) callconv(.c) ?*anyopaque;

pub fn register() !void {
    try Object.register("LibPreForm", "QmlPlaceSupports");
}
fn translated(text: [:0]const u8) qt.QVariant {
    const value = qt.QCoreApplication.translate(allocator, "PreForm::LibPreForm::Helper::QmlPlaceSupports", text);
    defer allocator.free(value);
    return qt.QVariant.new24(value);
}
pub const Placement = struct {
    object: qt.QObject,
    operation: ?*anyopaque = null,
    status: ReturnStatus = .initial,
    message: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ .{ "qml_getError()", "QString" }, .{ "qml_getWarning()", "QString" }, .{ "qml_getResultScene()", "QObject*" }, .{ "qml_createTask(QObject*,QObject*,QVariantList,QObject*)", "QObject*" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        const slot = builder.addSlot("taskReturned(PreForm::Task::I_Task::ReturnStatus)");
        slot.setAccess(qt.qmetaobject_enums.Access.Private);
        slot.delete();
    }
    pub fn init(object: qt.QObject) !*Placement {
        const self = try allocator.create(Placement);
        self.* = .{ .object = object, .message = translated("Model replace has not finished.") };
        return self;
    }
    pub fn deinit(self: *Placement) void {
        if (self.operation) |operation| preform_destroy_model_replace(operation);
        self.message.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Placement, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (index) {
            0 => {
                if (self.operation) |operation| preform_model_replace_error(operation, self.status, self.message.data().?);
                writeString(args, self.message);
            },
            1 => {
                const flag = if (self.operation) |operation| preform_model_replace_warning(operation, self.status) else 0;
                const value = translated(switch (flag) {
                    1 => "There was an error applying supports to the new model.",
                    2 => "Some of the support points could not be applied to the model..",
                    else => "",
                });
                defer value.delete();
                writeString(args, value);
            },
            2 => {
                const library = try native_context.library();
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const scene = preform_model_replace_scene(library.base, self.operation, self.status, registry.objects.qml_scene.size, diagnostic.data().?);
                if (scene) |pointer| own(pointer);
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = scene;
            },
            3 => {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
                const result = self.create(args) catch |err| {
                    self.reject(switch (err) {
                        error.ExpectedNativeScene => "Expected native source and imported scenes.",
                        error.ExpectedNativeSupportSettings => "Expected native support settings.",
                        error.InvalidReplacementId => "Expected model UUIDs from the source scene.",
                        error.ReplacementPending => "A model replacement is still pending.",
                        else => return err,
                    });
                    return;
                };
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = result;
            },
            4 => {
                const operation = self.operation orelse return;
                const sender = self.object.sender();
                if (sender.ptr == null or preform_model_replace_handle(operation) != @as(?*anyopaque, @ptrCast(sender.ptr)) or self.status.isTerminal()) return;
                const status = qml.arg(ReturnStatus, args, 1).*;
                if (status.isTerminal()) self.status = status;
            },
            else => {},
        }
    }
    fn create(self: *Placement, args: qml.Args) !?*anyopaque {
        if (self.operation) |operation| {
            if (!self.status.isTerminal() and preform_model_replace_handle(operation) != null) return error.ReplacementPending;
            preform_destroy_model_replace(operation);
        }
        self.operation = null;
        self.status = .initial;
        const pending = translated("Model replace has not finished.");
        defer pending.delete();
        self.message.swap(pending);
        const old = try require(qml.arg(?*anyopaque, args, 1).*, "PreForm::Core::QmlScene", error.ExpectedNativeScene);
        const imported = try require(qml.arg(?*anyopaque, args, 2).*, "PreForm::Core::QmlScene", error.ExpectedNativeScene);
        const knobs = try require(qml.arg(?*anyopaque, args, 4).*, "knobs::SupportSettingsProvider", error.ExpectedNativeSupportSettings);
        const list = qml.variant(qt.qmetatype_enums.Type.QVariantList, args[3].?);
        defer list.delete();
        const values = list.toList(allocator);
        defer allocator.free(values);
        defer for (values) |value| value.delete();
        const ids = try allocator.alloc(Id, values.len);
        defer allocator.free(ids);
        for (values, ids) |value, *id| {
            const uuid = value.toUuid();
            defer uuid.delete();
            if (uuid.isNull()) return error.InvalidReplacementId;
            const variant = qml.variant(qt.qmetatype_enums.Type.QUuid, @ptrCast(uuid.ptr));
            defer variant.delete();
            const found = try qml.invoke(old, "hasModel(QUuid)", &.{variant});
            defer found.delete();
            if (!found.toBool()) return error.InvalidReplacementId;
            id.* = @as(*const Id, @ptrCast(@alignCast(uuid.ptr))).*;
        }
        const library = try native_context.library();
        const diagnostic = qt.QVariant.new24("");
        defer diagnostic.delete();
        var handle: ?*anyopaque = null;
        const operation = preform_create_model_replace(library.base, @ptrCast(old.ptr), @ptrCast(imported.ptr), ids.ptr, ids.len, @ptrCast(knobs.ptr), &handle, diagnostic.data().?) orelse {
            self.message.swap(diagnostic);
            return null;
        };
        errdefer preform_destroy_model_replace(operation);
        const object = qt.QObject{ .ptr = @ptrCast(handle.?) };
        errdefer object.delete();
        if (object.metaObject().indexOfSignal("returning(PreForm::Task::I_Task::ReturnStatus)") < 0) return error.ModelReplaceStatusConnectionFailed;
        const connection = qt.QObject.connect5(object, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1taskReturned(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
        connection.delete();
        self.operation = operation;
        own(handle.?);
        return handle;
    }
    fn reject(self: *Placement, text: []const u8) void {
        const value = qt.QVariant.new24(text);
        defer value.delete();
        self.message.swap(value);
    }
};
fn own(pointer: *anyopaque) void {
    qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
}
fn writeString(args: qml.Args, value: qt.QVariant) void {
    if (args[0] == null) return;
    qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, args[0].?);
    _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, args[0].?, value.constData());
}
fn require(pointer: ?*anyopaque, name: [:0]const u8, failure: anyerror) !qt.QObject {
    const object = qt.QObject{ .ptr = @ptrCast(pointer orelse return failure) };
    if (!object.inherits(name)) return failure;
    return object;
}
