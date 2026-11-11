//! AppImageUpdate owns release discovery, zsync transport, and image replacement.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const options = @import("build_options");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Updater);
const Call = qt.qobjectdefs_enums.Call;
const MetaType = qt.qmetatype_enums.Type;
const State = enum { general, searching, update_available, updating, updated, unavailable, disabled, unrecoverable_error };
const Operation = enum { idle, check, install };
const Preferences = struct { autoUpdateActive: bool = false, notifyOnUpdate: bool = false };
const Property = enum(i32) {
    autoUpdateActive,
    notifyOnUpdate,
    showUpdateNotAvailable,
    backgroundUpdaterEnabled,
    relaunchPending,
    updateState,
    currentVersion,
    availableVersion,
    releaseUrl,
    errorCode,
    packageFormat,
    lastExitCode,

    fn qtTypeName(self: Property) [:0]const u8 {
        return switch (self) {
            .autoUpdateActive, .notifyOnUpdate, .showUpdateNotAvailable, .backgroundUpdaterEnabled, .relaunchPending => "bool",
            .lastExitCode => "int",
            .updateState, .currentVersion, .availableVersion, .releaseUrl, .errorCode, .packageFormat => "QString",
        };
    }

    fn isWritable(self: Property) bool {
        return switch (self) {
            .autoUpdateActive, .notifyOnUpdate => true,
            else => false,
        };
    }
};
const Method = enum(i32) {
    changed,
    relaunchRequested,
    updateAvailable,
    updateInstalled,
    startEditing,
    leaveEditing,
    searchForUpdate,
    qml_CheckForUpdates,
    updatePreform,
    relaunchPreform,
    cancelRelaunch,
};
var restart: ?*Updater = null;

/// True while the updater has asked to restart into the image it replaced.
/// A canceled quit withdraws the request.
pub fn isRelaunchPending() bool {
    return restart != null;
}

pub const Updater = struct {
    object: qt.QObject,
    settings: qt.QSettings,
    process: qt.QProcess,
    poll: qt.QTimer,
    timeout: qt.QTimer,
    feedback: qt.QTimer,
    image: []const u8,
    enabled: bool,
    state: State,
    operation: Operation = .idle,
    preferences: Preferences,
    draft: Preferences,
    editing: bool = false,
    show_current: bool = false,
    manual: bool = false,
    error_code: []const u8 = "",
    last_exit: i32 = 0,
    destroying: bool = false,

    pub fn register() !void {
        try Object.register("PreFormLinux", "Updater");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "changed()", "relaunchRequested()", "updateAvailable()", "updateInstalled()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "startEditing()", "leaveEditing(bool)", "searchForUpdate()", "qml_CheckForUpdates()", "updatePreform()", "relaunchPreform()", "cancelRelaunch()" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        inline for (std.enums.values(Property)) |kind| {
            const property = builder.addProperty32(@tagName(kind), kind.qtTypeName(), @intFromEnum(Method.changed));
            property.setReadable(true);
            property.setWritable(kind.isWritable());
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Updater {
        const self = try allocator.create(Updater);
        errdefer allocator.destroy(self);
        const environment = qt.QProcessEnvironment.systemEnvironment();
        defer environment.delete();
        const image = environment.value(allocator, "APPIMAGE");
        errdefer allocator.free(image);
        const info = qt.QFileInfo.new2(image);
        defer info.delete();
        const enabled = options.update_backend == .appimage and image.len != 0 and info.isFile() and info.isExecutable();
        self.* = .{
            .object = object,
            .settings = qt.QSettings.new14(object),
            .process = qt.QProcess.new2(object),
            .poll = qt.QTimer.new2(object),
            .timeout = qt.QTimer.new2(object),
            .feedback = qt.QTimer.new2(object),
            .image = image,
            .enabled = enabled,
            .state = if (options.update_backend == .disabled) .disabled else if (enabled) .general else .unavailable,
            .preferences = .{},
            .draft = .{},
        };
        self.settings.beginGroup("AppImageUpdater");
        inline for (comptime std.meta.fieldNames(Preferences)) |key| {
            const value = self.settings.value2(key);
            defer value.delete();
            @field(self.preferences, key) = value.toBool();
        }
        self.draft = self.preferences;
        // The update tool is not part of this application's Qt runtime.
        const tool_environment = qt.QProcessEnvironment.systemEnvironment();
        defer tool_environment.delete();
        for ([_][]const u8{ "LD_LIBRARY_PATH", "QT_PLUGIN_PATH", "QML_IMPORT_PATH", "QML2_IMPORT_PATH", "QT_QPA_PLATFORM_PLUGIN_PATH" }) |key| tool_environment.remove(key);
        self.process.setProcessEnvironment(tool_environment);
        self.process.setProgram(options.appimage_update_tool);
        // CLI progress is for terminals; the existing UI owns progress display.
        const null_device = qt.QProcess.nullDevice(allocator);
        defer allocator.free(null_device);
        self.process.setStandardOutputFile(null_device);
        self.process.setStandardErrorFile(null_device);
        self.process.onFinished2(onFinished);
        self.process.onErrorOccurred(onError);
        self.poll.setSingleShot(true);
        self.poll.onTimeout(onPoll);
        self.timeout.setSingleShot(true);
        self.timeout.onTimeout(onTimeout);
        self.feedback.setSingleShot(true);
        self.feedback.onTimeout(onFeedback);
        if (enabled and self.optedIn()) self.poll.start(5000);
        return self;
    }

    pub fn deinit(self: *Updater) void {
        self.destroying = true;
        if (restart == self) restart = null;
        self.poll.stop();
        self.timeout.stop();
        self.feedback.stop();
        if (self.process.state() != qt.qprocess_enums.ProcessState.NotRunning) {
            self.process.kill();
            _ = self.process.waitForFinished1(3000);
        }
        self.process.delete();
        self.poll.delete();
        self.timeout.delete();
        self.feedback.delete();
        self.settings.delete();
        allocator.free(self.image);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Updater, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .autoUpdateActive => qml.arg(bool, args, 0).* = self.draft.autoUpdateActive,
                .notifyOnUpdate => qml.arg(bool, args, 0).* = self.draft.notifyOnUpdate,
                .showUpdateNotAvailable => qml.arg(bool, args, 0).* = self.show_current,
                .backgroundUpdaterEnabled => qml.arg(bool, args, 0).* = self.enabled,
                .relaunchPending => qml.arg(bool, args, 0).* = restart == self,
                .updateState => writeText(args[0].?, @tagName(self.state)),
                .currentVersion => writeText(args[0].?, options.version),
                // The native helper exposes update availability, not a release version.
                .availableVersion => writeText(args[0].?, ""),
                .releaseUrl => writeText(args[0].?, "https://github.com/" ++ options.release_repository ++ "/releases/latest"),
                .errorCode => writeText(args[0].?, self.error_code),
                .packageFormat => writeText(args[0].?, @tagName(options.package_format)),
                .lastExitCode => qml.arg(i32, args, 0).* = self.last_exit,
            }
        } else if (call == Call.WriteProperty) {
            const property: Property = @enumFromInt(index);
            if (!self.enabled or !property.isWritable()) return;
            switch (property) {
                .autoUpdateActive => self.draft.autoUpdateActive = qml.arg(bool, args, 0).*,
                .notifyOnUpdate => self.draft.notifyOnUpdate = qml.arg(bool, args, 0).*,
                else => unreachable,
            }
            self.emit(.changed);
        } else if (call == Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .changed, .relaunchRequested, .updateAvailable, .updateInstalled => {},
                .startEditing => {
                    self.editing = true;
                    self.draft = self.preferences;
                    self.emit(.changed);
                },
                .leaveEditing => self.leaveEditing(qml.arg(bool, args, 1).*),
                .searchForUpdate, .qml_CheckForUpdates => self.begin(.check, true),
                .updatePreform => if (self.state == .update_available) self.begin(.install, true),
                .relaunchPreform => if (self.enabled and self.state == .updated and restart == null) {
                    restart = self;
                    self.emit(.changed);
                    self.emit(.relaunchRequested);
                },
                .cancelRelaunch => {
                    if (restart == self) restart = null;
                    self.emit(.changed);
                },
            }
        }
    }

    fn optedIn(self: *Updater) bool {
        return self.preferences.autoUpdateActive or self.preferences.notifyOnUpdate;
    }

    fn leaveEditing(self: *Updater, save: bool) void {
        if (save and self.enabled and self.editing) {
            inline for (comptime std.meta.fieldNames(Preferences)) |key| {
                const value = qt.QVariant.new8(@field(self.draft, key));
                defer value.delete();
                self.settings.setValue(key, value);
            }
            self.settings.sync();
            if (self.settings.status() != qt.qsettings_enums.Status.NoError) {
                self.fail("preferences_write_failed");
                return;
            }
            self.preferences = self.draft;
        }
        self.draft = self.preferences;
        self.editing = false;
        if (self.enabled and self.optedIn()) self.poll.start(5000) else self.poll.stop();
        self.emit(.changed);
    }

    fn begin(self: *Updater, operation: Operation, manual: bool) void {
        if (!self.enabled or self.operation != .idle or self.state == .updated or self.process.state() != qt.qprocess_enums.ProcessState.NotRunning) return;
        const info = qt.QFileInfo.new2(self.image);
        defer info.delete();
        if (!info.isFile() or !info.isReadable()) {
            self.fail("appimage_unavailable");
            return;
        }
        self.feedback.stop();
        self.show_current = false;
        self.error_code = "";
        self.last_exit = 0;
        self.operation = operation;
        self.manual = manual;
        self.state = if (operation == .check) .searching else .updating;
        self.process.setArguments(allocator, &.{ if (operation == .check) "--check-for-update" else "--overwrite", self.image });
        self.timeout.start(if (operation == .check) 120000 else 1800000);
        self.process.start2();
        self.emit(.changed);
    }

    fn fail(self: *Updater, code: []const u8) void {
        self.timeout.stop();
        self.operation = .idle;
        self.state = .unrecoverable_error;
        self.error_code = code;
        self.emit(.changed);
    }

    fn emit(self: *Updater, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }

    fn onFinished(process: qt.QProcess, exit_code: i32, exit_status: i32) callconv(.c) void {
        const self = Object.from(process.parent());
        if (self.destroying or self.operation == .idle) return;
        self.timeout.stop();
        self.last_exit = exit_code;
        const operation = self.operation;
        self.operation = .idle;
        if (exit_status != qt.qprocess_enums.ExitStatus.NormalExit) {
            self.fail("helper_crashed");
            return;
        }
        switch (operation) {
            .idle => unreachable,
            .check => switch (exit_code) {
                0 => {
                    self.state = .general;
                    self.show_current = self.manual;
                    if (self.manual) self.feedback.start(10000);
                },
                1 => {
                    self.state = .update_available;
                    if (self.preferences.notifyOnUpdate) self.emit(.updateAvailable);
                },
                else => {
                    self.fail("update_check_failed");
                    return;
                },
            },
            .install => {
                if (exit_code != 0) {
                    self.fail("update_install_failed");
                    return;
                }
                self.state = .updated;
                self.emit(.updateInstalled);
            },
        }
        self.emit(.changed);
        if (self.state == .update_available and self.preferences.autoUpdateActive and !self.editing) self.begin(.install, false);
    }

    fn onError(process: qt.QProcess, code: i32) callconv(.c) void {
        const self = Object.from(process.parent());
        if (self.destroying or self.operation == .idle) return;
        if (code == qt.qprocess_enums.ProcessError.FailedToStart) self.fail("helper_start_failed");
    }

    fn onPoll(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        if (!self.enabled or !self.optedIn() or self.state == .updated) return;
        if (!self.editing) self.begin(.check, false);
        self.poll.start(24 * 60 * 60 * 1000);
    }

    fn onTimeout(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        if (self.operation == .idle) return;
        self.fail("helper_timeout");
        self.process.kill();
    }

    fn onFeedback(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        self.show_current = false;
        self.emit(.changed);
    }
};

fn writeText(destination: *anyopaque, text: []const u8) void {
    const value = qt.QVariant.new24(text);
    defer value.delete();
    qt.QMetaType.destruct(MetaType.QString, destination);
    _ = qt.QMetaType.construct(MetaType.QString, destination, value.constData());
}
