//! Shared last-used dialog folder, with the desktop's encoded settings key.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Registry);
const key = "fileDialogDefaultFolder2";

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "FileDialogRegistry");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("UI", "FileDialogRegistry", @ptrCast(object.ptr), null) < 0)
        return error.FileDialogRegistryRegistrationFailed;
    return object;
}
pub const Registry = struct {
    pub const qt_class_name = "PreForm::UI::FileDialogRegistry";
    object: qt.QObject,
    settings: qt.QSettings,
    folder: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("fileDialogDefaultFolderChanged()");
        signal.delete();
        const method = builder.addMethod2("setDialogDefaultFolder(QUrl)", "void");
        method.setParameterNames(allocator, &.{"url"});
        method.delete();
        const property = builder.addProperty32("fileDialogDefaultFolder", "QString", 0);
        property.setReadable(true);
        property.setWritable(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Registry {
        const self = try allocator.create(Registry);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object), .folder = qt.QVariant.new24("") };
        errdefer self.deinit();
        self.settings.beginGroup("PreFormFileDialogRegistry");
        const fallback = qt.QVariant.new();
        defer fallback.delete();
        const stored = self.settings.value(key, fallback);
        defer stored.delete();
        if (stored.isValid()) {
            const encoded = stored.toString(allocator);
            defer allocator.free(encoded);
            const text = qt.QByteArray.fromBase64(allocator, encoded);
            defer allocator.free(text);
            const decoded = if (std.mem.startsWith(u8, text, "file:")) local: {
                const url = qt.QUrl.new3(text);
                defer url.delete();
                break :local url.toLocalFile(allocator);
            } else try allocator.dupe(u8, text);
            defer allocator.free(decoded);
            self.folder.delete();
            self.folder = qt.QVariant.new24(decoded);
        }
        return self;
    }
    pub fn deinit(self: *Registry) void {
        self.folder.delete();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn set(self: *Registry, url: qt.QUrl) !void {
        const text = if (url.isLocalFile()) url.toLocalFile(allocator) else url.toString(allocator);
        defer allocator.free(text);
        const next = qt.QVariant.new24(text);
        defer next.delete();
        const meta = next.metaType();
        defer meta.delete();
        if (meta.equals(next.constData(), self.folder.constData())) return;
        self.folder.swap(next);
        const encoded = try allocator.alloc(u8, std.base64.standard.Encoder.calcSize(text.len));
        defer allocator.free(encoded);
        _ = std.base64.standard.Encoder.encode(encoded, text);
        const stored = qt.QVariant.new24(encoded);
        defer stored.delete();
        self.settings.setValue(key, stored);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    pub fn dispatch(self: *Registry, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, args[0].?);
            _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, args[0].?, self.folder.constData());
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const value = qml.variant(qt.qmetatype_enums.Type.QString, args[0].?);
            defer value.delete();
            const text = value.toString(allocator);
            defer allocator.free(text);
            const url = qt.QUrl.new3(text);
            defer url.delete();
            try self.set(url);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (index == 0) Object.emit(self.object, 0, args[0..1]) else try self.set(.{ .ptr = @ptrCast(args[1].?) });
        }
    }
};
