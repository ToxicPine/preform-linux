//! Desktop support clipboard, model recall, and contact-location reuse policy.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const actions = @import("../project/actions.zig");
const native = @import("native.zig");
const profile = @import("profile.zig");
const tracker = @import("tracker.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Call = qt.qobjectdefs_enums.Call;
const Signal = enum(i32) { recallActiveChanged, stateChanged };
const Field = enum(i32) { canCopy, canCopyModelSettings, canPaste, allTargetsReuseContactLocations, featureEnabled, recallActive };
const Method = enum(i32) { qml_copySettings = 2, qml_copyModelSettings, qml_pasteSettings };
const mime = "application/x-preform-support-settings-fas-v1";
const service = "SupportSettingsController";
extern fn preform_support_controller_services(usize, *?*anyopaque, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_feature_enabled(usize, *bool) callconv(.c) c_int;
extern fn preform_support_clipboard_available(usize, *bool) callconv(.c) c_int;
extern fn preform_support_selected_source(usize, qt.QObject, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_clipboard_source(usize, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_source_identity(*const anyopaque) callconv(.c) usize;
extern fn preform_support_source_delete(*anyopaque) callconv(.c) void;
extern fn preform_support_source_knobs(usize, *const anyopaque, *?*anyopaque) callconv(.c) c_int;
extern fn preform_support_targets_reuse(usize, qt.QObject, qt.QObject, *bool) callconv(.c) c_int;

const Source = struct {
    pointer: *anyopaque,
    fn deinit(self: Source) void {
        preform_support_source_delete(self.pointer);
    }
    fn identity(self: Source) usize {
        return preform_support_source_identity(self.pointer);
    }
    fn settings(self: Source) !qt.QObject {
        var object: ?*anyopaque = null;
        if (preform_support_source_knobs((try native_context.library()).base, self.pointer, &object) != 1)
            return error.NativeModelSupportSettingsFailed;
        return .{ .ptr = @ptrCast(object orelse return error.NativeModelSupportSettingsFailed) };
    }
};

pub fn createSingleton(settings_tracker: qt.QObject) !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "SupportSettingsControllerObject");
    try Object.alias("LibPreForm", "SupportSettingsController");
    const object = try Object.create(null);
    errdefer object.delete();
    try Object.from(object).configure(settings_tracker);
    if (abi.preform_register_native_singleton("LibPreForm.Native", "SupportSettingsController", @ptrCast(object.ptr), null) < 0)
        return error.SupportControllerRegistrationFailed;
    return object;
}

const Controller = struct {
    pub const qt_class_name = "PreForm::LibPreForm::SupportSettingsController";
    object: qt.QObject,
    settings_tracker: ?qt.QObject = null,
    has_mime: bool = false,
    recall_active: bool = false,
    recalled_source: usize = 0,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ "()", "bool");
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const descriptor = builder.addProperty32(@tagName(field), "bool", @intFromEnum(if (field == .recallActive) Signal.recallActiveChanged else Signal.stateChanged));
            descriptor.setReadable(true);
            descriptor.setWritable(field == .recallActive);
            descriptor.setStdCppSet(field == .recallActive);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        allocator.destroy(self);
    }
    fn configure(self: *Controller, settings_tracker: qt.QObject) !void {
        if (!settings_tracker.inherits("PreForm::LibPreForm::SupportSettingsTracker")) return error.ExpectedSupportSettingsTracker;
        self.settings_tracker = settings_tracker;
        const configured = try native_context.get();
        var clipboard: ?*anyopaque = null;
        var features: ?*anyopaque = null;
        if (preform_support_controller_services(configured.library.base, &clipboard, &features) != 1)
            return error.NativeSupportControllerServicesUnavailable;
        inline for (.{ "defaultKnobsChanged()", "supportSettingsChanged()" }) |signal| {
            if (!relay.onSignal(settings_tracker, signal, self.object, self, service, stateChanged))
                return error.SupportControllerConnectionFailed;
        }
        if (!relay.onSignal(clipboard.?, "hasSupportsChanged()", self.object, self, service, stateChanged) or
            !relay.onSignal(features.?, "flagsChanged()", self.object, self, service, stateChanged) or
            !relay.onPropertyChange(configured.project_info, "scene", self.object, self, service, sceneChanged))
            return error.SupportControllerConnectionFailed;
        const desktop_clipboard = qt.QGuiApplication.clipboard();
        if (desktop_clipboard.ptr != null and !relay.onSignal(desktop_clipboard, "dataChanged()", self.object, self, service, refreshMime))
            return error.SupportControllerConnectionFailed;
        self.refreshMime();
    }
    fn tracked(self: *Controller) !qt.QObject {
        return self.settings_tracker orelse error.SupportControllerNotConfigured;
    }
    fn info() !qt.QObject {
        return .{ .ptr = @ptrCast((try native_context.get()).project_info) };
    }
    fn scene() !qt.QObject {
        return native.child(try info(), "scene");
    }
    fn selectedSource() !?Source {
        var source: ?*anyopaque = null;
        return switch (preform_support_selected_source((try native_context.library()).base, try scene(), &source)) {
            1 => .{ .pointer = source orelse return error.NativeSelectedSupportsFailed },
            0 => null,
            else => error.NativeSelectedSupportsFailed,
        };
    }
    fn selected() !bool {
        var ids = try actions.ids(try info(), .selected);
        defer ids.deinit(allocator);
        return ids.count() != 0;
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn stateChanged(self: *Controller) void {
        self.emit(.stateChanged);
    }
    fn sceneChanged(self: *Controller) !void {
        self.refreshMime();
        try self.refreshRecall();
        self.emit(.stateChanged);
    }
    fn refreshMime(self: *Controller) void {
        const clipboard = qt.QGuiApplication.clipboard();
        const data = if (clipboard.ptr != null) clipboard.mimeData() else qt.QMimeData{ .ptr = null };
        const present = data.ptr != null and data.hasFormat(mime);
        if (present == self.has_mime) return;
        self.has_mime = present;
        self.emit(.stateChanged);
    }
    fn recall(self: *Controller, source: Source) !void {
        const original = try source.settings();
        defer original.delete();
        const adapted = try profile.retarget(original, tracker.defaults(try self.tracked()));
        defer if (adapted) |value| value.delete();
        try tracker.setSettings(try self.tracked(), adapted orelse original);
    }
    fn refreshRecall(self: *Controller) !void {
        if (!self.recall_active) return;
        const source = try selectedSource() orelse {
            self.recalled_source = 0;
            return;
        };
        defer source.deinit();
        if (source.identity() == self.recalled_source) return;
        // The original compares Core::Supports identity, not model identity.
        self.recalled_source = source.identity();
        try self.recall(source);
    }
    fn setRecall(self: *Controller, active: bool) !void {
        if (active == self.recall_active) return;
        self.recall_active = active;
        self.emit(.recallActiveChanged);
        if (!active) self.recalled_source = 0 else try self.refreshRecall();
    }
    fn copy(self: *Controller, settings: qt.QObject) !bool {
        const text = try profile.capture(settings, tracker.defaults(try self.tracked())) orelse return false;
        defer text.delete();
        const bytes = text.toString(allocator);
        defer allocator.free(bytes);
        const clipboard = qt.QGuiApplication.clipboard();
        if (clipboard.ptr == null) return false;
        const data = qt.QMimeData.new();
        data.setData(mime, bytes);
        data.setText(bytes);
        clipboard.setMimeData(data);
        self.refreshMime();
        return true;
    }
    fn paste(self: *Controller) !bool {
        if (!try selected()) return false;
        const clipboard = qt.QGuiApplication.clipboard();
        if (clipboard.ptr != null) {
            const data = clipboard.mimeData();
            if (data.ptr != null and data.hasFormat(mime)) {
                const text = data.data(allocator, mime);
                defer allocator.free(text);
                if (try profile.restore(text, tracker.defaults(try self.tracked()))) |settings| {
                    defer settings.delete();
                    try tracker.setSettings(try self.tracked(), settings);
                    return true;
                }
            }
        }
        // A rejected FAS payload still falls back to the SDK model clipboard,
        // matching the original paste path after its diagnostic handling.
        var pointer: ?*anyopaque = null;
        switch (preform_support_clipboard_source((try native_context.library()).base, &pointer)) {
            0 => return false,
            1 => {},
            else => return error.NativeClipboardSupportsFailed,
        }
        const source = Source{ .pointer = pointer orelse return error.NativeClipboardSupportsFailed };
        defer source.deinit();
        try self.recall(source);
        return true;
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            const result = qml.result(bool, args) orelse return;
            result.* = switch (@as(Field, @enumFromInt(index))) {
                .canCopy => try selected(),
                .canCopyModelSettings => blk: {
                    const source = try selectedSource() orelse break :blk false;
                    defer source.deinit();
                    break :blk true;
                },
                .canPaste => blk: {
                    if (!try selected()) break :blk false;
                    if (self.has_mime) break :blk true;
                    var available: bool = undefined;
                    if (preform_support_clipboard_available((try native_context.library()).base, &available) != 1) return error.NativeClipboardSupportsFailed;
                    break :blk available;
                },
                .allTargetsReuseContactLocations => blk: {
                    var reuse: bool = undefined;
                    if (preform_support_targets_reuse((try native_context.library()).base, try scene(), tracker.settings(try self.tracked()), &reuse) != 1) return error.NativeSupportReuseCheckFailed;
                    break :blk reuse;
                },
                .featureEnabled => blk: {
                    var enabled: bool = undefined;
                    if (preform_support_feature_enabled((try native_context.library()).base, &enabled) != 1) return error.NativeSupportFeatureCheckFailed;
                    break :blk enabled;
                },
                .recallActive => self.recall_active,
            };
        } else if (call == Call.WriteProperty) {
            if (index != @intFromEnum(Field.recallActive)) unreachable;
            try self.setRecall(qml.arg(bool, args, 0).*);
        } else if (call == Call.InvokeMetaMethod) {
            if (index < std.enums.values(Signal).len) {
                self.emit(@enumFromInt(index));
                return;
            }
            const success = switch (@as(Method, @enumFromInt(index))) {
                .qml_copySettings => if (try selected()) try self.copy(tracker.settings(try self.tracked())) else false,
                .qml_copyModelSettings => blk: {
                    const source = try selectedSource() orelse break :blk false;
                    defer source.deinit();
                    const settings = try source.settings();
                    defer settings.delete();
                    break :blk try self.copy(settings);
                },
                .qml_pasteSettings => try self.paste(),
            };
            if (qml.result(bool, args)) |result| result.* = success;
        }
    }
};
