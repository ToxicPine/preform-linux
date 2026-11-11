//! The original shared firmware-download task factory, backed by the SDK task.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Factory);
extern fn preform_make_firmware_download(usize, *const anyopaque, ?*anyopaque, *anyopaque) callconv(.c) ?*anyopaque;

pub fn register() !void {
    try Object.register("LibPreForm.Native", "SharedTaskFactory");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("SharedDeviceUtils.Tasks", "SharedTaskFactory", @ptrCast(object.ptr), null) < 0) return error.SharedTaskFactoryRegistrationFailed;
    return object;
}
pub const Factory = struct {
    object: qt.QObject,
    message: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("errorChanged()");
        signal.delete();
        const method = builder.addMethod2("qml_makeFirmwareDownloadTask(QString,QObject*)", "QObject*");
        method.delete();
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
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index == 1) {
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
            const source = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
            defer source.delete();
            const text = source.toString(allocator);
            defer allocator.free(text);
            const url = qt.QUrl.new3(text);
            defer url.delete();
            const configured = native_context.get() catch {
                const diagnostic = qt.QVariant.new24("The native SDK is unavailable.");
                defer diagnostic.delete();
                self.updateMessage(diagnostic);
                return;
            };
            const library = configured.library;
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const handle = preform_make_firmware_download(library.base, @ptrCast(url.ptr), qml.arg(?*anyopaque, args, 2).*, diagnostic.data().?);
            self.updateMessage(diagnostic);
            if (handle) |pointer| qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(pointer) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = handle;
        }
    }
    fn updateMessage(self: *Factory, message: qt.QVariant) void {
        self.message.swap(message);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
};
