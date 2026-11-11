//! Desktop undo/redo policy using the SDK's own owning project commands.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(History);
const MetaCallback = *const fn (qt.QObject) callconv(.c) qt.QMetaObject;
const CastCallback = *const fn (qt.QObject, [*:0]const u8) callconv(.c) ?*anyopaque;
const CallCallback = *const fn (qt.QObject, i32, i32, *?*anyopaque) callconv(.c) i32;
const ReceiveCallback = *const fn (qt.QObject, *anyopaque, bool) callconv(.c) bool;
extern fn preform_history_object(qt.QMetaObject) callconv(.c) ?*anyopaque;
extern fn preform_history_hooks(qt.QObject, MetaCallback, CastCallback, CallCallback, ReceiveCallback) callconv(.c) void;
extern fn preform_history_base_cast(qt.QObject, [*:0]const u8) callconv(.c) ?*anyopaque;
extern fn preform_history_base_call(qt.QObject, i32, i32, *?*anyopaque, *i32) callconv(.c) bool;
extern fn preform_destroy_command(*anyopaque) callconv(.c) void;
extern fn preform_execute_command(*anyopaque, *anyopaque, *anyopaque, bool, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_command_name(*const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_history_volume(*const anyopaque, qt.QObject, i32, ?*const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_history_print_setting(*const anyopaque, qt.QObject, i32, ?*const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_make_scene_command(*const anyopaque, i32, *const anyopaque, *anyopaque, *anyopaque) callconv(.c) ?*anyopaque;

var instance: ?*History = null;

pub fn availableRunner() ?qt.QObject {
    const history = instance orelse return null;
    return if (history.busy) null else history.object;
}

pub fn createSingleton() !qt.QObject {
    const base = try History.baseMetaObject();
    if (abi.preform_register_native_type("LibPreForm.Native", "ProjectCommandRunner", @ptrCast(base.ptr), null, null) < 0)
        return error.CommandRunnerTypeRegistrationFailed;
    try Object.registerUncreatable("LibPreForm", "ProjectCommandHistory");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "CommandHistory", @ptrCast(object.ptr), null) < 0)
        return error.CommandHistoryRegistrationFailed;
    return object;
}

pub const VolumeOperation = enum { duplicate, remove, rename, switch_volume };

pub fn pushScene(scene: qt.QObject, volume: i32, label: []const u8) !bool {
    const history = instance orelse return error.MissingProjectCommandHistory;
    if (history.busy) return false;
    if (!scene.inherits("PreForm::Core::QmlScene")) return error.ExpectedNativeScene;
    const configured = try native_context.get();
    const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
    const active = info.property("activeBuildVolumeIndex");
    defer active.delete();
    if (volume < 0 or active.toInt() != volume) return false;
    const name = qt.QVariant.new24(label);
    defer name.delete();
    const message = qt.QVariant.new24("");
    defer message.delete();
    const factory = configured.library.pointer(*const anyopaque, registry.lifecycle.make_push_scene_command);
    const command = preform_make_scene_command(factory, volume, @import("../native/abi.zig").coreScene(@ptrCast(scene.ptr)), name.data().?, message.data().?) orelse {
        logFailure(message);
        return error.NativeSceneCommandFailed;
    };
    try history.submit(command, true);
    return true;
}

pub fn changePrintSetting(volume: i32, profile: ?*const anyopaque) !bool {
    const history = instance orelse return error.MissingProjectCommandHistory;
    if (history.busy) return false;
    const configured = try native_context.get();
    const message = qt.QVariant.new24("");
    defer message.delete();
    const function = configured.library.pointer(*const anyopaque, registry.lifecycle.command_change_print_setting);
    if (preform_history_print_setting(function, history.object, volume, profile, message.data().?) != 1) {
        logFailure(message);
        return error.NativePrintSettingCommandFailed;
    }
    return true;
}

pub fn changeVolume(operation: VolumeOperation, volume: i32, name: ?qt.QVariant) !bool {
    const history = instance orelse return error.MissingProjectCommandHistory;
    if (history.busy) return false;
    const configured = try native_context.get();
    const offset = switch (operation) {
        .duplicate => registry.lifecycle.command_duplicate_volume,
        .remove => registry.lifecycle.command_remove_volume,
        .rename => registry.lifecycle.command_rename_volume,
        .switch_volume => registry.lifecycle.command_switch_volume,
    };
    const message = qt.QVariant.new24("");
    defer message.delete();
    const result = preform_history_volume(configured.library.pointer(*const anyopaque, offset), history.object, volume, if (name) |value| value.constData() else null, message.data().?);
    if (result != 1) {
        logFailure(message);
        return error.NativeProjectMutationFailed;
    }
    return true;
}

pub const History = struct {
    object: qt.QObject,
    entries: std.ArrayList(*anyopaque) = .empty,
    position: usize = 0,
    busy: bool = false,

    pub fn baseMetaObject() !qt.QMetaObject {
        const configured = try native_context.get();
        return .{ .ptr = @ptrCast(@constCast(configured.library.pointer(*const anyopaque, registry.lifecycle.command_runner_metaobject))) };
    }

    pub fn newObject() !qt.QObject {
        const object = preform_history_object(try baseMetaObject()) orelse return error.OutOfMemory;
        return .{ .ptr = @ptrCast(object) };
    }

    pub fn installHooks(object: qt.QObject, meta: MetaCallback, cast: CastCallback, call: CallCallback) void {
        preform_history_hooks(object, meta, cast, call, receive);
    }

    pub const baseMetacast = preform_history_base_cast;
    pub fn baseMetacall(object: qt.QObject, kind: i32, index: i32, args: *?*anyopaque) i32 {
        var result: i32 = undefined;
        if (!preform_history_base_call(object, kind, index, args, &result)) {
            std.debug.print("{{\"event\":\"qml_dispatch_failed\",\"class\":\"ProjectCommandHistory\",\"code\":\"NativeBaseMetacallFailed\"}}\n", .{});
            std.process.exit(1);
        }
        return result;
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "canUndoChanged()", "canRedoChanged()", "undoStringChanged()", "redoStringChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "undo()", "redo()", "clear()" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        inline for (.{ "canUndo", "canRedo", "undoString", "redoString" }, 0..) |name, index| {
            const property = builder.addProperty32(name, if (index < 2) "bool" else "QString", @intCast(index));
            property.setReadable(true);
            property.setWritable(false);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*History {
        if (instance != null) return error.DuplicateProjectCommandHistory;
        const self = try allocator.create(History);
        self.* = .{ .object = object };
        instance = self;
        return self;
    }

    pub fn deinit(self: *History) void {
        instance = null;
        for (self.entries.items) |command| preform_destroy_command(command);
        self.entries.deinit(allocator);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *History, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (index < 2) {
                qml.arg(bool, args, 0).* = if (index == 0) self.position > 0 else self.position < self.entries.items.len;
            } else {
                const name = qt.QVariant.new24("");
                defer name.delete();
                const command = if (index == 2 and self.position > 0) self.entries.items[self.position - 1] else if (index == 3 and self.position < self.entries.items.len) self.entries.items[self.position] else null;
                if (command) |value| {
                    if (preform_command_name(value, name.data().?) != 1) return error.NativeCommandNameUnavailable;
                }
                qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, args[0].?);
                _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, args[0].?, name.constData());
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index >= 4) {
            if (self.busy) return;
            self.busy = true;
            defer self.busy = false;
            if (index == 4) {
                if (self.position == 0) return;
                try execute(self.entries.items[self.position - 1], true);
                self.position -= 1;
            } else if (index == 5) {
                if (self.position == self.entries.items.len) return;
                try execute(self.entries.items[self.position], false);
                self.position += 1;
            } else {
                std.debug.assert(index == 6);
                self.discardRedo(0);
                self.position = 0;
            }
            self.changed();
        }
    }

    fn submit(self: *History, command: *anyopaque, owning: bool) !void {
        var retained = false;
        defer if (owning and !retained) preform_destroy_command(command);
        if (self.busy) return;
        self.busy = true;
        defer self.busy = false;
        if (owning) try self.entries.ensureUnusedCapacity(allocator, 1);
        try execute(command, false);
        if (owning) {
            self.discardRedo(self.position);
            self.entries.appendAssumeCapacity(command);
            self.position += 1;
            retained = true;
            self.changed();
        }
    }

    fn discardRedo(self: *History, from: usize) void {
        for (self.entries.items[from..]) |command| preform_destroy_command(command);
        self.entries.shrinkRetainingCapacity(from);
    }

    fn changed(self: *History) void {
        for (0..4) |index| {
            var args = [_]?*anyopaque{null};
            Object.emit(self.object, @intCast(index), &args);
        }
    }
};

fn execute(command: *anyopaque, undo: bool) !void {
    const configured = try native_context.get();
    const message = qt.QVariant.new24("");
    defer message.delete();
    const notify = configured.library.pointer(*const anyopaque, registry.lifecycle.notify_all_volume_data);
    if (preform_execute_command(command, configured.scene_manager, configured.project_info, undo, notify, message.data().?) != 1) {
        logFailure(message);
        return error.NativeProjectCommandFailed;
    }
}

fn logFailure(message: qt.QVariant) void {
    const text = message.toString(allocator);
    defer allocator.free(text);
    std.log.err("Project command: {s}", .{text});
}

fn receive(object: qt.QObject, command: *anyopaque, owning: bool) callconv(.c) bool {
    Object.from(object).submit(command, owning) catch |err| {
        std.log.err("Project command history: {s}", .{@errorName(err)});
        return false;
    };
    return true;
}
