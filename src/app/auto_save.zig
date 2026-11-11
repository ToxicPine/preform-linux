//! Desktop recovery-file lifetime and deferred autosave requests.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Manager);
const FactoryObject = qml.Object(Factory);
const Signal = enum(i32) { triggered, autoSaveCreationDateStringChanged, hasRecoverableAutoSaveChanged, autoSaveRequestedChanged, enabledChanged };
const Method = enum(i32) { getAutoSaveFileUrl = std.enums.values(Signal).len, discardAutoSave, startTimer, onUserSaved, triggerIfRequested, setEnabled, qml_setIntervalMinutes };
const Property = enum(i32) { autoSaveCreationDateString, hasRecoverableAutoSave, autoSaveRequested, enabled };
extern "c" fn getenv([*:0]const u8) ?[*:0]const u8;

pub fn createSingleton(preferences: qt.QObject) !qt.QObject {
    try Object.registerUncreatable("LibPreForm", "AutoSaveManager");
    try FactoryObject.registerUncreatable("LibPreForm.Native", "AutoSaveManagerFactoryObject");
    const object = try FactoryObject.create(null);
    errdefer object.delete();
    FactoryObject.from(object).preferences = preferences;
    if (abi.preform_register_native_singleton("LibPreForm.Native", "AutoSaveManagerFactory", @ptrCast(object.ptr), null) < 0)
        return error.AutoSaveFactoryRegistrationFailed;
    return object;
}

fn create(tracker: qt.QObject, enabled: bool, minutes: i32) !qt.QObject {
    inline for (.{ "isProjectDirty", "isProjectEmpty" }) |name| {
        const value = tracker.property(name);
        defer value.delete();
        if (value.typeId() != qt.qmetatype_enums.Type.Bool) return error.ExpectedAutoSaveTracker;
    }
    // The controller is part of its tracker: callbacks and timers cannot outlive
    // that QObject. Preferences are read once, as in the desktop constructor.
    const object = try Object.create(tracker);
    errdefer object.delete();
    const self = Object.from(object);
    self.tracker = tracker;
    self.enabled = enabled;
    if (self.blocked) return object;
    const directory = try recoveryDirectory();
    defer allocator.free(directory);
    const base = qt.QDir.new2();
    defer base.delete();
    if (directory.len == 0 or !base.mkpath(directory)) {
        self.blocked = true;
        const encoded = try std.json.Stringify.valueAlloc(allocator, directory, .{});
        defer allocator.free(encoded);
        std.debug.print("{{\"event\":\"auto_save_unavailable\",\"code\":\"directory_unavailable\",\"directory\":{s}}}\n", .{encoded});
        return object;
    }
    const folder = qt.QDir.new4(directory);
    defer folder.delete();
    self.file_path = folder.filePath(allocator, "recovery.form");
    self.recoverable = qt.QFile.exists2(self.file_path);
    self.timer.setInterval2(@as(i64, minutes) * 60_000);
    if (!relay.onSignal(tracker, "isProjectDirtyChanged()", object, self, "AutoSaveManager", Manager.start) or
        !relay.onSignal(tracker, "isProjectEmptyChanged()", object, self, "AutoSaveManager", Manager.start) or
        !relay.onSignal(qt.QCoreApplication.instance(), "aboutToQuit()", object, self, "AutoSaveManager", Manager.quitting))
        return error.AutoSaveConnectionFailed;
    return object;
}

fn recoveryDirectory() ![]const u8 {
    const locations = qt.QStandardPaths.standardLocations(allocator, qt.qstandardpaths_enums.StandardLocation.AppLocalDataLocation);
    defer {
        for (locations) |path| allocator.free(path);
        allocator.free(locations);
    }
    const root = if (getenv("PREFORM_ENV_DATA_DIRECTORY")) |value| std.mem.span(value) else if (locations.len != 0) locations[0] else "";
    if (root.len == 0) return allocator.dupe(u8, "");
    const folder = qt.QDir.new4(root);
    defer folder.delete();
    return folder.filePath(allocator, "autosave");
}

const Factory = struct {
    pub const qt_class_name = "Morpfer::AutoSaveManagerFactory";
    preferences: qt.QObject = .{ .ptr = null },
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("create(QObject*)", "QObject*");
        method.setParameterNames(allocator, &.{"projectModifiedTracker"});
        method.delete();
    }
    pub fn init(_: qt.QObject) !*Factory {
        const self = try allocator.create(Factory);
        self.* = .{};
        return self;
    }
    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Factory, call: i32, _: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedAutoSaveTracker;
        const enabled = self.preferences.property("autoSaveEnabled");
        defer enabled.delete();
        const interval = self.preferences.property("autoSaveIntervalMinutes");
        defer interval.delete();
        if (enabled.typeId() != qt.qmetatype_enums.Type.Bool or interval.typeId() != qt.qmetatype_enums.Type.Int)
            return error.ExpectedAutoSavePreferences;
        const object = try create(.{ .ptr = @ptrCast(pointer) }, enabled.toBool(), interval.toInt());
        if (qml.result(?*anyopaque, args)) |result| result.* = @ptrCast(object.ptr) else object.delete();
    }
};

const Manager = struct {
    pub const qt_class_name = "PreForm::LibPreForm::AutoSaveManager";
    object: qt.QObject,
    timer: qt.QTimer,
    tracker: qt.QObject = .{ .ptr = null },
    file_path: []const u8 = &.{},
    blocked: bool,
    enabled: bool = false,
    recoverable: bool = false,
    requested: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ "()");
            if (name == .autoSaveCreationDateStringChanged) signal.setConst();
            signal.delete();
        }
        inline for (std.enums.values(Method)) |name| {
            const signature = switch (name) {
                .setEnabled => "setEnabled(bool)",
                .qml_setIntervalMinutes => "qml_setIntervalMinutes(int)",
                else => @tagName(name) ++ "()",
            };
            const method = builder.addMethod2(signature, if (name == .getAutoSaveFileUrl) "QUrl" else "void");
            if (name == .getAutoSaveFileUrl) method.setConst();
            if (name == .setEnabled) method.setParameterNames(allocator, &.{"enabled"});
            if (name == .qml_setIntervalMinutes) method.setParameterNames(allocator, &.{"minutes"});
            method.delete();
        }
        inline for (std.enums.values(Property)) |name| {
            const signal: Signal = switch (name) {
                .autoSaveCreationDateString => .autoSaveCreationDateStringChanged,
                .hasRecoverableAutoSave => .hasRecoverableAutoSaveChanged,
                .autoSaveRequested => .autoSaveRequestedChanged,
                .enabled => .enabledChanged,
            };
            const property = builder.addProperty32(@tagName(name), if (name == .autoSaveCreationDateString) "QString" else "bool", @intFromEnum(signal));
            property.setReadable(true);
            property.setWritable(name == .enabled);
            property.setStdCppSet(name == .enabled);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Manager {
        const self = try allocator.create(Manager);
        self.* = .{
            .object = object,
            .timer = qt.QTimer.new2(object),
            .blocked = if (getenv("FORMLABS_DISABLE_AUTOSAVE")) |value| std.mem.eql(u8, std.mem.span(value), "1") else false,
        };
        self.timer.setSingleShot(true);
        return self;
    }
    pub fn ready(self: *Manager) !void {
        self.timer.onTimeout(timeout);
    }
    pub fn deinit(self: *Manager) void {
        self.timer.delete();
        allocator.free(self.file_path);
        allocator.destroy(self);
    }
    fn emit(self: *Manager, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn timeout(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        self.requested = true;
        self.emit(.autoSaveRequestedChanged);
    }
    fn quitting(self: *Manager) void {
        if (!self.blocked) self.remove();
    }
    fn remove(self: *Manager) void {
        if (self.file_path.len != 0 and qt.QFile.exists2(self.file_path)) _ = qt.QFile.remove2(self.file_path);
    }
    fn start(self: *Manager) void {
        if (self.blocked or !self.enabled or self.timer.isActive()) return;
        const dirty = self.tracker.property("isProjectDirty");
        defer dirty.delete();
        const empty = self.tracker.property("isProjectEmpty");
        defer empty.delete();
        if (dirty.toBool() and !empty.toBool()) self.timer.start2();
    }
    fn setEnabled(self: *Manager, value: bool) void {
        if (self.blocked or self.enabled == value) return;
        self.enabled = value;
        if (value) {
            self.start();
        } else {
            self.timer.stop();
            if (self.requested) {
                self.requested = false;
                self.emit(.autoSaveRequestedChanged);
            }
            self.remove();
        }
        self.emit(.enabledChanged);
    }
    fn date(self: *Manager) qt.QVariant {
        if (self.blocked or !self.recoverable) return qt.QVariant.new24("");
        const file = qt.QFileInfo.new2(self.file_path);
        defer file.delete();
        const modified = file.fileTime(qt.qfiledevice_enums.FileTime.FileModificationTime);
        defer modified.delete();
        const text = modified.toString2(allocator, "dd.MM.yyyy hh:mm:ss");
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    pub fn dispatch(self: *Manager, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => switch (@as(Property, @enumFromInt(index))) {
                .autoSaveCreationDateString => {
                    const value = self.date();
                    defer value.delete();
                    try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
                },
                else => if (qml.result(bool, args)) |result| {
                    result.* = !self.blocked and switch (@as(Property, @enumFromInt(index))) {
                        .hasRecoverableAutoSave => self.recoverable,
                        .autoSaveRequested => self.requested,
                        .enabled => self.enabled,
                        else => unreachable,
                    };
                },
            },
            qt.qobjectdefs_enums.Call.WriteProperty => if (index == @intFromEnum(Property.enabled)) self.setEnabled(qml.arg(bool, args, 0).*),
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => {
                if (index < std.enums.values(Signal).len) {
                    self.emit(@enumFromInt(index));
                    return;
                }
                switch (@as(Method, @enumFromInt(index))) {
                    .getAutoSaveFileUrl => {
                        // A missing/unwritable directory must never fall back to
                        // a relative recovery file in the working directory.
                        const url = if (self.blocked or self.file_path.len == 0) qt.QUrl.new() else qt.QUrl.fromLocalFile(self.file_path);
                        defer url.delete();
                        const result = qt.QVariant.new26(url);
                        defer result.delete();
                        try qml.store(args[0], qt.qmetatype_enums.Type.QUrl, result);
                    },
                    .discardAutoSave => if (!self.blocked and self.recoverable) {
                        self.remove();
                        self.recoverable = false;
                        self.emit(.hasRecoverableAutoSaveChanged);
                    },
                    .startTimer => self.start(),
                    .onUserSaved => if (!self.blocked and self.enabled) {
                        self.timer.start2();
                        self.remove();
                    },
                    .triggerIfRequested => if (self.requested) {
                        // The desktop clears this flag without a second change
                        // signal, then hands the deferred save to its UI state.
                        self.requested = false;
                        self.emit(.triggered);
                    },
                    .setEnabled => self.setEnabled(qml.arg(bool, args, 1).*),
                    .qml_setIntervalMinutes => self.timer.setInterval2(@as(i64, qml.arg(i32, args, 1).*) * 60_000),
                }
            },
            else => {},
        }
    }
};
