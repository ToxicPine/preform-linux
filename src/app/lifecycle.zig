//! The first-frame handoff to native background loading and print-cache cleanup.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const registry = @import("server_registry");
const Shared = @import("../native/shared.zig").Shared;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Lifecycle);
const Start = *const fn (*anyopaque) callconv(.c) void;
extern fn preform_start_material_loading(Start, *anyopaque) callconv(.c) c_int;

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "ApplicationLifecycleObject");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "ApplicationLifecycle", @ptrCast(object.ptr), null) < 0)
        return error.ApplicationLifecycleRegistrationFailed;
    return object;
}

const Lifecycle = struct {
    pub const qt_class_name = "Morpfer::ApplicationLifecycle";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("completeDeferredInit()", "void");
        method.delete();
    }
    pub fn init(_: qt.QObject) !*Lifecycle {
        return allocator.create(Lifecycle);
    }
    pub fn deinit(self: *Lifecycle) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Lifecycle, call: i32, _: i32, _: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const configured = try native_context.get();
        const start = configured.library.pointer(Start, registry.lifecycle.load_materials_background);
        if (preform_start_material_loading(start, configured.api) < 0)
            return error.NativeBackgroundMaterialStartupFailed;
        try cleanPrintCache();
    }
};

fn cleanPrintCache() !void {
    const library = try native_context.library();
    var paths = try Shared.fromMetaType(library, registry.objects.paths, "PreForm::Common::Paths");
    defer paths.release(library);
    const name = qt.QVariant.new24("Prints/");
    defer name.delete();
    const result = try qml.invoke(.{ .ptr = @ptrCast(paths.object.?) }, "dataSubdirectory(QString)", &.{name});
    defer result.delete();
    const path = result.toString(allocator);
    defer allocator.free(path);
    // The native path helper returns empty when directory creation fails.
    // An empty QDirIterator path would instead walk the working directory.
    if (path.len == 0) return;
    const now = qt.QDateTime.currentDateTime2();
    defer now.delete();
    const cutoff = now.addDays(-14);
    defer cutoff.delete();
    const entries = qt.QDirIterator.new7(path, qt.qdir_enums.Filter.Files, qt.qdiriterator_enums.IteratorFlag.Subdirectories);
    defer entries.delete();
    const directories = qt.QDir.new2();
    defer directories.delete();
    while (entries.hasNext()) {
        const file = entries.next(allocator);
        defer allocator.free(file);
        const info = qt.QFileInfo.new2(file);
        defer info.delete();
        const modified = info.lastModified();
        defer modified.delete();
        if (modified.toMSecsSinceEpoch() >= cutoff.toMSecsSinceEpoch()) continue;
        if (!qt.QFile.remove2(file)) continue;
        const parent = info.absolutePath(allocator);
        defer allocator.free(parent);
        // rmdir checks actual emptiness atomically. A filtered isEmpty check
        // followed by removeRecursively can destroy hidden files in that folder.
        _ = directories.rmdir(parent);
    }
}
