//! Restore the desktop support factory through the SDK's original QML entry points.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Factory);
const Id = extern struct { data1: u32 = 0, data2: u16 = 0, data3: u16 = 0, data4: [8]u8 = @splat(0) };
const Request = extern struct {
    model: ?*anyopaque = null,
    replacement: ?*anyopaque = null,
    model_id: Id = .{},
    knobs: ?*anyopaque = null,
    contacts: ?*anyopaque = null,
    future: ?*anyopaque = null,
    scene: ?*anyopaque = null,
    error_future: ?*anyopaque = null,
    // The original desktop's omitted-argument MOC branch supplies -1, not zero.
    threshold: f32 = -1,
};
extern fn preform_support_task(usize, c_int, *const Request, *anyopaque) callconv(.c) ?*anyopaque;
const signatures = .{
    "qml_makeSupportGenerationTask(QObject*,QUuid,QObject*,QObject*,QObject*,QObject*,QObject*)",
    "qml_makeSupportGenerationTask(QObject*,QUuid,QObject*,QObject*,QObject*,QObject*)",
    "qml_makeSupportGenerationTaskUsingExistingModelSettings(QObject*,QUuid,QObject*,QObject*,QObject*,QObject*)",
    "qml_makeSupportGenerationTaskUsingExistingModelSettings(QObject*,QUuid,QObject*,QObject*,QObject*)",
    "qml_makeReplacementModelSupportGenerationTask(QObject*,QUuid,QObject*,QObject*,QObject*,QObject*,QObject*)",
    "qml_makeClampContactLocationsTask(QObject*,QObject*,QObject*,QObject*)",
    "qml_makeContactLocationsFuture()",
    "qml_makeContactLocationsFutureFromCurrentContactLocations(QObject*,float)",
    "qml_makeContactLocationsFutureFromCurrentContactLocations(QObject*)",
    "qml_makeFutureSupports()",
};

pub fn register() !void {
    try Object.register("LibPreForm.Native", "SupportGenerationTaskFactory");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("SupportGeneration", "SupportGenerationTaskFactory", @ptrCast(object.ptr), null) < 0) return error.SupportTaskFactoryRegistrationFailed;
    return object;
}
pub const Factory = struct {
    object: qt.QObject,
    message: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("errorChanged()");
        signal.delete();
        inline for (signatures) |signature| {
            const method = builder.addMethod2(signature, "QObject*");
            method.delete();
        }
        const property = builder.addProperty32("error", "QString", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Factory {
        const self = try allocator.create(Factory);
        self.* = .{ .object = object, .message = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Factory) void {
        self.message.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Factory, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and args[0] != null) {
            qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, args[0].?);
            _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, args[0].?, self.message.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index >= 1) {
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
            const configured = native_context.get() catch {
                const diagnostic = qt.QVariant.new24("The native SDK is unavailable.");
                defer diagnostic.delete();
                self.updateMessage(diagnostic);
                return;
            };
            const operation = index - 1;
            var request: Request = .{};
            if (operation <= 5 or operation == 7 or operation == 8) request.model = pointer(args, 1);
            switch (operation) {
                0, 1 => {
                    request.model_id = qml.arg(Id, args, 2).*;
                    request.knobs = pointer(args, 3);
                    request.contacts = pointer(args, 4);
                    request.future = pointer(args, 5);
                    request.scene = pointer(args, 6);
                    if (operation == 0) request.error_future = pointer(args, 7);
                },
                2, 3 => {
                    request.model_id = qml.arg(Id, args, 2).*;
                    request.contacts = pointer(args, 3);
                    request.future = pointer(args, 4);
                    request.scene = pointer(args, 5);
                    if (operation == 2) request.error_future = pointer(args, 6);
                },
                4 => {
                    request.model_id = qml.arg(Id, args, 2).*;
                    request.replacement = pointer(args, 3);
                    request.contacts = pointer(args, 4);
                    request.future = pointer(args, 5);
                    request.scene = pointer(args, 6);
                    request.knobs = pointer(args, 7);
                },
                5 => {
                    request.contacts = pointer(args, 2);
                    request.future = pointer(args, 3);
                    request.knobs = pointer(args, 4);
                },
                7 => request.threshold = qml.arg(f32, args, 2).*,
                6, 8, 9 => {},
                else => unreachable,
            }
            validate(operation, request) catch |err| {
                const diagnostic = qt.QVariant.new24(switch (err) {
                    error.FinishedSupportFuture => "The support-generation output is already finished.",
                    error.MissingSupportModel => "Choose a model in the support-generation scene.",
                    error.ContactFutureDependency => "Contact input and output must be distinct.",
                    error.InvalidContactThreshold => "Choose a finite contact-location threshold.",
                    else => "A support-generation argument has the wrong native type.",
                });
                defer diagnostic.delete();
                self.updateMessage(diagnostic);
                return;
            };
            const library = configured.library;
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const object = preform_support_task(library.base, operation, &request, diagnostic.data().?);
            self.updateMessage(diagnostic);
            if (object) |value| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(value) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = object;
        }
    }
    fn updateMessage(self: *Factory, message: qt.QVariant) void {
        self.message.swap(message);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
};
fn pointer(args: qml.Args, index: usize) ?*anyopaque {
    return qml.arg(?*anyopaque, args, index).*;
}

fn require(value: ?*anyopaque, name: [:0]const u8) !qt.QObject {
    const object = qt.QObject{ .ptr = @ptrCast(value orelse return error.InvalidSupportObject) };
    if (!object.inherits(name)) return error.InvalidSupportObject;
    return object;
}
fn fresh(value: ?*anyopaque, name: [:0]const u8) !void {
    const object = try require(value, name);
    const finished = object.property("isFinished");
    defer finished.delete();
    if (finished.toBool()) return error.FinishedSupportFuture;
}
fn validate(operation: i32, request: Request) !void {
    if (operation <= 5 or operation == 7 or operation == 8) _ = try require(request.model, "PreForm::Core::QmlModel");
    if (operation <= 4) {
        _ = try require(request.scene, "PreForm::Core::QmlScene");
        _ = try require(request.contacts, "PreForm::Core::U_QmlContactLocationGenerationResult");
        try fresh(request.future, "PreForm::Core::U_QmlSupports");
        if (std.meta.eql(request.model_id, Id{})) return error.MissingSupportModel;
        if (request.error_future) |value| _ = try require(value, "U_QString");
    }
    switch (operation) {
        0, 1 => _ = try require(request.knobs, "knobs::SupportSettingsProvider"),
        4 => {
            _ = try require(request.replacement, "PreForm::Core::QmlModel");
            _ = try require(request.knobs, "knobs::SupportSettingsProvider");
        },
        5 => {
            _ = try require(request.contacts, "PreForm::Core::U_QmlContactLocationGenerationResult");
            try fresh(request.future, "PreForm::Core::U_QmlContactLocationGenerationResult");
            _ = try require(request.knobs, "knobs::SupportGeneration");
            if (request.contacts == request.future) return error.ContactFutureDependency;
        },
        7, 8 => if (!std.math.isFinite(request.threshold)) {
            return error.InvalidContactThreshold;
        },
        else => {},
    }
}
