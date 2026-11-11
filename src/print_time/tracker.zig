//! Desktop print-time properties and notifications, implemented with libqt6zig.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const jobs = @import("estimate.zig");
const times = @import("state.zig");
const allocator = std.heap.c_allocator;
const Call = qt.qobjectdefs_enums.Call;
const MetaType = qt.qmetatype_enums.Type;
const Object = qml.Object(Tracker);

const Method = enum(i32) {
    printTimeComponentsChanged,
    printTimeChanged,
    inputsChanged,
    backgroundTaskRunningChanged,
    backgroundTaskFinished,
    alwaysUpdateTimeEstimateWhileEditingChanged,
    onPrintTimeCalculated,
    onPrintTimeBreakdownCalculated,
    update,
    activeBuildVolumeSwitchedTo,
    onInputDestroyed,
};

const Property = enum(i32) {
    text,
    prePrintText,
    coolingToRemovalText,
    printingText,
    haveCalculation,
    backgroundTaskRunning,
    knobs,
    alwaysUpdateTimeEstimateWhileEditing,
};

pub const Tracker = struct {
    object: qt.QObject,
    timer: qt.QTimer,
    state: times.State = .{},
    scene: qt.QObject = .{ .ptr = null },
    knobs: qt.QObject = .{ .ptr = null },
    owned_scene: qt.QObject = .{ .ptr = null },
    always_update: bool = true,
    running: bool = false,

    pub fn register() !void {
        try Object.register("PreFormLinux", "PrintTimeTracker");
        try Object.alias("LibPreForm", "PrintTimeTracker");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "printTimeComponentsChanged()", "printTimeChanged(QString)", "inputsChanged()", "backgroundTaskRunningChanged()", "backgroundTaskFinished()", "alwaysUpdateTimeEstimateWhileEditingChanged()" }) |signature| {
            const method = builder.addSignal(signature);
            method.delete();
        }
        inline for (.{ "onPrintTimeCalculated(double)", "onPrintTimeBreakdownCalculated(QVariantMap)", "update(QObject*)", "activeBuildVolumeSwitchedTo(QObject*)" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        const destroyed_slot = builder.addSlot("onInputDestroyed(QObject*)");
        destroyed_slot.setAccess(qt.qmetaobject_enums.Access.Private);
        destroyed_slot.delete();
        inline for (.{
            .{ "text", "QString", Method.printTimeComponentsChanged, false },
            .{ "prePrintText", "QString", Method.printTimeComponentsChanged, false },
            .{ "coolingToRemovalText", "QString", Method.printTimeComponentsChanged, false },
            .{ "printingText", "QString", Method.printTimeComponentsChanged, false },
            .{ "haveCalculation", "bool", Method.printTimeComponentsChanged, false },
            .{ "backgroundTaskRunning", "bool", Method.backgroundTaskRunningChanged, false },
            .{ "knobs", "QObject*", Method.inputsChanged, true },
            .{ "alwaysUpdateTimeEstimateWhileEditing", "bool", Method.alwaysUpdateTimeEstimateWhileEditingChanged, true },
        }) |entry| {
            const property = builder.addProperty32(entry[0], entry[1], @intFromEnum(entry[2]));
            property.setReadable(true);
            property.setWritable(entry[3]);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Tracker {
        const self = try allocator.create(Tracker);
        self.* = .{ .object = object, .timer = qt.QTimer.new2(object) };
        self.timer.setSingleShot(true);
        self.timer.onTimeout(onTimeout);
        return self;
    }

    pub fn deinit(self: *Tracker) void {
        self.releaseOwnedScene();
        self.timer.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Tracker, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .text => try writeTime(args[0].?, self.state.minutes),
                .prePrintText => try writeTime(args[0].?, self.state.components[0]),
                .printingText => try writeTime(args[0].?, self.state.components[1]),
                .coolingToRemovalText => try writeTime(args[0].?, self.state.components[2]),
                .haveCalculation => qml.arg(bool, args, 0).* = self.state.calculated,
                .backgroundTaskRunning => qml.arg(bool, args, 0).* = self.running,
                .knobs => qml.arg(?*anyopaque, args, 0).* = @ptrCast(self.knobs.ptr),
                .alwaysUpdateTimeEstimateWhileEditing => qml.arg(bool, args, 0).* = self.always_update,
            }
        } else if (call == Call.WriteProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .knobs => {
                    const object = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 0).*) };
                    if (self.knobs.ptr == object.ptr) return;
                    self.knobs = object;
                    self.watchInput(object);
                    self.emit(.inputsChanged);
                    try self.invalidate();
                },
                .alwaysUpdateTimeEstimateWhileEditing => {
                    const enabled = qml.arg(bool, args, 0).*;
                    if (self.always_update == enabled) return;
                    self.always_update = enabled;
                    self.emit(.alwaysUpdateTimeEstimateWhileEditingChanged);
                    if (!self.state.calculated) try self.invalidate();
                },
                else => {},
            }
        } else if (call == Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .onPrintTimeCalculated => {
                    const previous = times.wholeMinutes(self.state.minutes);
                    if (!self.state.calculate(qml.arg(f64, args, 1).*)) return;
                    self.timer.stop();
                    self.setRunning(false);
                    try self.notify(previous);
                },
                .onPrintTimeBreakdownCalculated => {
                    const value = qml.variant(MetaType.QVariantMap, args[1].?);
                    defer value.delete();
                    var map = value.toMap(allocator);
                    defer {
                        for (map.keys()) |key| allocator.free(key);
                        for (map.values()) |item| item.delete();
                        map.deinit(allocator);
                    }
                    var components: [3]?f64 = @splat(null);
                    inline for (.{ "prePrintTime", "printingTime", "coolingToRemovalTime" }, 0..) |key, component| {
                        if (map.get(key)) |item| {
                            var ok = false;
                            const minutes = item.toDouble1(&ok);
                            if (ok) components[component] = minutes;
                        }
                    }
                    self.state.breakdown(components);
                    self.timer.stop();
                    self.setRunning(false);
                    self.emit(.printTimeComponentsChanged);
                },
                .activeBuildVolumeSwitchedTo => {
                    const scene = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).*) };
                    if (self.scene.ptr == scene.ptr) return;
                    self.setScene(scene, false);
                    self.emit(.inputsChanged);
                    try self.invalidate();
                },
                .update => {
                    const diff = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).*) };
                    if (diff.ptr == null) return;
                    const scene = objectProperty(diff, "newScene");
                    // SceneDiff::newSceneForQML creates a fresh JS-owned wrapper.
                    // This native property read creates no JS handle to collect it.
                    const owned = scene.ptr != null and
                        std.mem.eql(u8, scene.metaObject().className(), "PreForm::Core::QmlScene") and
                        scene.parent().ptr == null and
                        qt.QQmlEngine.objectOwnership(scene) == qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership;
                    self.setScene(scene, owned);
                    inline for (.{ "flxFilesProbablyChanged", "visibleModelsChanged", "printScaleCorrectionChanged" }) |name| {
                        const value = diff.property(name);
                        defer value.delete();
                        if (value.toBool()) {
                            self.emit(.inputsChanged);
                            try self.invalidate();
                            return;
                        }
                    }
                },
                .onInputDestroyed => {
                    const object = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).*) };
                    var changed = false;
                    if (self.owned_scene.ptr == object.ptr) self.owned_scene.ptr = null;
                    if (self.knobs.ptr == object.ptr) {
                        self.knobs.ptr = null;
                        changed = true;
                    }
                    if (self.scene.ptr == object.ptr) {
                        self.scene.ptr = null;
                        changed = true;
                    }
                    if (changed) {
                        self.emit(.inputsChanged);
                        try self.invalidate();
                    }
                },
                else => {},
            }
        }
    }

    fn setScene(self: *Tracker, scene: qt.QObject, owned: bool) void {
        if (self.scene.ptr == scene.ptr) return;
        self.scene = scene;
        self.releaseOwnedScene();
        self.owned_scene = if (owned) scene else .{ .ptr = null };
        self.watchInput(scene);
    }

    fn releaseOwnedScene(self: *Tracker) void {
        if (self.owned_scene.ptr == null) return;
        _ = qt.QObject.disconnect(self.owned_scene, "2destroyed(QObject*)", self.object, "1onInputDestroyed(QObject*)");
        self.owned_scene.delete();
        self.owned_scene.ptr = null;
    }

    fn watchInput(self: *Tracker, object: qt.QObject) void {
        if (object.ptr == null) return;
        const connection = qt.QObject.connect5(object, "2destroyed(QObject*)", self.object, "1onInputDestroyed(QObject*)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
        connection.delete();
    }

    fn invalidate(self: *Tracker) !void {
        const previous = times.wholeMinutes(self.state.minutes);
        self.state.invalidate();
        self.timer.stop();
        self.setRunning(false);
        try self.notify(previous);
        if (self.always_update and self.scene.ptr != null and self.knobs.ptr != null) self.timer.start(0);
    }

    fn notify(self: *Tracker, previous: ?u32) !void {
        self.emit(.printTimeComponentsChanged);
        if (previous == times.wholeMinutes(self.state.minutes)) return;
        const text = try formatMinutes(self.state.minutes);
        defer allocator.free(text);
        const value = qt.QVariant.new24(text);
        defer value.delete();
        var args = [_]?*anyopaque{ null, value.data() };
        Object.emit(self.object, @intFromEnum(Method.printTimeChanged), &args);
    }

    fn emit(self: *Tracker, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }

    fn setRunning(self: *Tracker, running: bool) void {
        if (self.running == running) return;
        self.running = running;
        self.emit(.backgroundTaskRunningChanged);
    }

    fn onTimeout(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        if (self.scene.ptr == null or self.knobs.ptr == null) return;
        const request = jobs.create(@ptrCast(self.scene.ptr.?), @ptrCast(self.knobs.ptr.?)) catch |err| {
            std.log.err("Cannot snapshot print-time inputs: {s}", .{@errorName(err)});
            return;
        };
        const revision = self.state.revision;
        self.setRunning(true);
        if (jobs.preform_start_estimate(self.object, request, revision, onFinished) != 1)
            onFinished(self.object, revision, -1, 0);
    }

    fn onFinished(object: qt.QObject, revision: u64, status: c_int, seconds: f64) callconv(.c) void {
        const self = Object.from(object);
        const previous = times.wholeMinutes(self.state.minutes);
        if (!self.state.estimate(revision, if (status == 1) seconds else null)) return;
        self.notify(previous) catch @panic("Out of memory formatting print time");
        self.setRunning(false);
        self.emit(.backgroundTaskFinished);
    }
};

fn objectProperty(object: qt.QObject, name: [:0]const u8) qt.QObject {
    const value = object.property(name);
    defer value.delete();
    if (!value.convert2(MetaType.QObjectStar)) return .{ .ptr = null };
    return .{ .ptr = @ptrCast(@as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).*) };
}

fn writeTime(destination: *anyopaque, minutes: ?f64) !void {
    const text = try formatMinutes(minutes);
    defer allocator.free(text);
    const value = qt.QVariant.new24(text);
    defer value.delete();
    qt.QMetaType.destruct(MetaType.QString, destination);
    _ = qt.QMetaType.construct(MetaType.QString, destination, value.constData());
}

fn formatMinutes(minutes: ?f64) ![]const u8 {
    const whole = times.wholeMinutes(minutes) orelse return allocator.dupe(u8, "");
    const hours = whole / 60;
    const remainder = whole % 60;
    const key: [:0]const u8 = if (whole == 0) "0 m" else if (hours == 0) "%1 m" else if (remainder == 0) "%1 h" else "%1 h %2 m";
    const translated = qt.QCoreApplication.translate(allocator, "PreForm::LibPreForm::QmlPrintTimeTracker", key);
    defer allocator.free(translated);
    var first_buffer: [20]u8 = undefined;
    var second_buffer: [20]u8 = undefined;
    const first = try std.fmt.bufPrint(&first_buffer, "{d}", .{if (hours == 0) remainder else hours});
    const second = try std.fmt.bufPrint(&second_buffer, "{d}", .{remainder});
    const with_first = try std.mem.replaceOwned(u8, allocator, translated, "%1", first);
    defer allocator.free(with_first);
    return std.mem.replaceOwned(u8, allocator, with_first, "%2", second);
}
