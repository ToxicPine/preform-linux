//! Original desktop commands over the SDK's owning project history.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const history = @import("history.zig");
const actions = @import("actions.zig");
const registry = @import("server_registry").project_commands;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Commands);
const Method = registry.Method;
extern fn preform_project_command_types() callconv(.c) c_int;
extern fn preform_project_command_native(usize, qt.QObject, qt.QObject, i32, i32, qml.Args) callconv(.c) c_int;
extern fn preform_project_command_split(usize, qt.QObject, qt.QObject, *const [16]u8, *bool) callconv(.c) c_int;
extern fn preform_project_command_setting(usize, qt.QObject, qt.QObject, qt.QObject, i32, i32, qt.QObject, qt.QObject, ?*const anyopaque) callconv(.c) c_int;

pub fn createSingleton() !qt.QObject {
    if (preform_project_command_types() <= 0) return error.ProjectCommandTypesUnavailable;
    // The SDK otherwise registers this pointer lazily when a printer property
    // is read. Command argument types must exist before Qt caches the methods.
    const library = try native_context.library();
    const printer_type = registry.printer_pointer_meta_type;
    if (abi.preform_register_meta_type(library.pointer(*const anyopaque, printer_type)) <= 0)
        return error.ProjectCommandPrinterTypeUnavailable;
    for (registry.enum_types) |offset| {
        if (abi.preform_register_meta_type(library.pointer(*const anyopaque, offset)) <= 0)
            return error.ProjectCommandEnumTypeUnavailable;
    }
    inline for (.{
        .{ "Core::Workspace", error.ProjectCommandWorkspaceTypeUnavailable },
        .{ "Core::QmlScene*", error.ProjectCommandSceneTypeUnavailable },
        .{ "PrintSettings::QmlPrintSetting*", error.ProjectCommandPrintSettingTypeUnavailable },
        .{ "Printer::I_Printer*", error.ProjectCommandPrinterTypeUnavailable },
    }) |entry| {
        const name = entry[0];
        const meta = qt.QMetaType.fromName("PreForm::" ++ name);
        defer meta.delete();
        if (!meta.isValid()) return entry[1];
        qt.QMetaType.registerNormalizedTypedef(name, meta);
    }
    try Object.registerUncreatable("LibPreForm", "ProjectCommands");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "ProjectCommands", @ptrCast(object.ptr), null) < 0)
        return error.ProjectCommandsRegistrationFailed;
    return object;
}

const Commands = struct {
    pub const qt_class_name = "PreForm::LibPreForm::ProjectCommands";
    object: qt.QObject,
    requested_count: i32 = 1,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (registry.methods) |spec| {
            const method = if (spec.signal) builder.addSignal(spec.signature) else builder.addMethod2(spec.signature, spec.result);
            if (spec.names.len != 0) method.setParameterNames(allocator, spec.names);
            method.delete();
        }
        const property = builder.addProperty32("requestedDuplicateCount", "int", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Commands {
        const self = try allocator.create(Commands);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Commands) void {
        allocator.destroy(self);
    }
    fn emit(self: *Commands) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.duplicateSelectedModelsRequested), &args);
    }
    pub fn dispatch(self: *Commands, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (qml.result(i32, args)) |result| result.* = self.requested_count;
            return;
        }
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        switch (method) {
            .duplicateSelectedModelsRequested => return self.emit(),
            .requestDuplicateSelectedModels => {
                self.requested_count = @max(1, qml.arg(i32, args, 1).*);
                return self.emit();
            },
            else => {},
        }
        if (method == .splitSelectedModelBodies) {
            if (qml.result(bool, args)) |result| result.* = false;
        }
        const runner = history.availableRunner() orelse return;
        const configured = try native_context.get();
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const volume = info.property("activeBuildVolumeIndex");
        defer volume.delete();
        switch (method) {
            .pushToActiveBuildVolume => {
                const scene = objectArgument(args, 1);
                if (scene.ptr == null or !scene.inherits("PreForm::Core::QmlScene")) return error.ExpectedNativeScene;
                const message = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
                defer message.delete();
                const text = message.toString(allocator);
                defer allocator.free(text);
                _ = try history.pushScene(scene, volume.toInt(), text);
            },
            .splitSelectedModelBodies => {
                var selected = try actions.ids(info, .visible_selected);
                defer selected.deinit(allocator);
                if (selected.count() != 1) return;
                var result: bool = false;
                if (preform_project_command_split(configured.library.base, runner, info, &selected.keys()[0], &result) != 1)
                    return error.NativeBodySplitFailed;
                if (qml.result(bool, args)) |target| target.* = result;
            },
            .changeActivePrintSettingWithAutoPrinterSelection,
            .changeActivePrintSettingWithManualPrinterSelection,
            .changeActivePrintSettingWithSupportsCleared,
            .changeActivePrintSettingWithSupportsMutated,
            => {
                const profile = objectArgument(args, 1);
                const printer = if (method == .changeActivePrintSettingWithManualPrinterSelection) objectArgument(args, 2) else qt.QObject{ .ptr = null };
                const supports = if (method == .changeActivePrintSettingWithSupportsMutated) args[2] else null;
                if (preform_project_command_setting(configured.library.base, runner, info, .{ .ptr = @ptrCast(configured.plugin_manager) }, index, volume.toInt(), profile, printer, supports) != 1)
                    return error.NativeProjectPrintSettingFailed;
            },
            else => if (preform_project_command_native(configured.library.base, runner, info, index, volume.toInt(), args) != 1)
                return error.NativeProjectMutationFailed,
        }
    }
};

fn objectArgument(args: qml.Args, index: usize) qt.QObject {
    return .{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, index).*) };
}
