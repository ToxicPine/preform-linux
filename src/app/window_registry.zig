//! Persist main-window geometry and visibility through Qt's settings backend.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(WindowRegistry);
const Visibility = qt.qwindow_enums.Visibility;
const Method = enum(i32) {
    windowChanged,
    handleWindowVisibleChanged,
    handleWindowVisibilityChanged,
    handleWindowXChanged,
    handleWindowYChanged,
    handleWindowWidthChanged,
    handleWindowHeightChanged,
    handleWindowDestroyed,
};

pub const WindowRegistry = struct {
    object: qt.QObject,
    settings: qt.QSettings,
    window: qt.QWindow = .{ .ptr = null },
    restored: bool = false,
    restoring: bool = false,
    wayland: bool,

    pub fn register() !void {
        try Object.register("PreFormLinux", "MainWindowRegistry");
        try Object.alias("UI", "MainWindowRegistry");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("windowChanged()");
        signal.delete();
        inline for (.{ "handleWindowVisibleChanged(bool)", "handleWindowVisibilityChanged()", "handleWindowXChanged()", "handleWindowYChanged()", "handleWindowWidthChanged()", "handleWindowHeightChanged()", "handleWindowDestroyed()" }) |signature| {
            const method = builder.addSlot(signature);
            method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        const property = builder.addProperty32("window", "QObject*", @intFromEnum(Method.windowChanged));
        property.setReadable(true);
        property.setWritable(true);
        property.delete();
    }

    pub fn init(object: qt.QObject) !*WindowRegistry {
        const self = try allocator.create(WindowRegistry);
        const platform = qt.QGuiApplication.platformName(allocator);
        defer allocator.free(platform);
        self.* = .{
            .object = object,
            .settings = qt.QSettings.new14(object),
            .wayland = std.mem.startsWith(u8, platform, "wayland"),
        };
        self.settings.beginGroup("MainWindow");
        return self;
    }

    pub fn deinit(self: *WindowRegistry) void {
        self.detach();
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *WindowRegistry, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            qml.arg(?*anyopaque, args, 0).* = @ptrCast(self.window.ptr);
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const object = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 0).*) };
            const window = qt.QWindow{ .ptr = if (object.ptr != null and object.inherits("QWindow")) @ptrCast(object.ptr) else null };
            if (self.window.ptr == window.ptr) return;
            self.detach();
            self.window = window;
            self.restored = false;
            if (window.ptr != null) {
                inline for (.{
                    .{ "2visibleChanged(bool)", "1handleWindowVisibleChanged(bool)" },
                    .{ "2visibilityChanged(QWindow::Visibility)", "1handleWindowVisibilityChanged()" },
                    .{ "2xChanged(int)", "1handleWindowXChanged()" },
                    .{ "2yChanged(int)", "1handleWindowYChanged()" },
                    .{ "2widthChanged(int)", "1handleWindowWidthChanged()" },
                    .{ "2heightChanged(int)", "1handleWindowHeightChanged()" },
                    .{ "2destroyed(QObject*)", "1handleWindowDestroyed()" },
                }) |connection| {
                    const handle = qt.QObject.connect(window, connection[0], self.object, connection[1]);
                    handle.delete();
                }
                if (window.isVisible()) self.restore();
            }
            self.notify();
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .windowChanged => {},
                .handleWindowVisibleChanged => if (qml.arg(bool, args, 1).*) {
                    self.restore();
                },
                .handleWindowDestroyed => {
                    self.window.ptr = null;
                    self.notify();
                },
                else => self.save(),
            }
        }
    }

    fn detach(self: *WindowRegistry) void {
        if (self.window.ptr == null) return;
        self.save();
        _ = self.window.disconnect4(self.object);
        self.window.ptr = null;
    }

    fn notify(self: *WindowRegistry) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.windowChanged), &args);
    }

    fn read(self: *WindowRegistry, key: []const u8, fallback: i32) i32 {
        const value = self.settings.value2(key);
        defer value.delete();
        var ok = false;
        const number = value.toInt1(&ok);
        return if (ok) number else fallback;
    }

    fn write(self: *WindowRegistry, key: []const u8, number: i32) void {
        const value = qt.QVariant.new4(number);
        defer value.delete();
        self.settings.setValue(key, value);
    }

    fn restore(self: *WindowRegistry) void {
        if (self.restored or self.window.ptr == null or !self.window.isVisible()) return;
        self.restored = true;
        self.restoring = true;
        defer self.restoring = false;
        const window = self.window;
        var width = @max(window.minimumWidth(), self.read("width", window.width()));
        var height = @max(window.minimumHeight(), self.read("height", window.height()));
        const screen = window.screen();
        if (screen.ptr != null) {
            const available = screen.availableGeometry();
            defer available.delete();
            width = @max(window.minimumWidth(), @min(width, available.width()));
            height = @max(window.minimumHeight(), @min(height, available.height()));
            if (!self.wayland and (self.settings.contains("x") or self.settings.contains("y"))) {
                const x = std.math.clamp(self.read("x", window.x()), available.x(), @max(available.x(), available.x() + available.width() - width));
                const y = std.math.clamp(self.read("y", window.y()), available.y(), @max(available.y(), available.y() + available.height() - height));
                window.setPosition2(x, y);
            }
        }
        window.setWidth(width);
        window.setHeight(height);
        // As upstream does, restore fullscreen sessions as maximized windows.
        const saved_visibility = self.read("visibility", Visibility.Windowed);
        if (saved_visibility == Visibility.Maximized or saved_visibility == Visibility.FullScreen)
            window.setVisibility(Visibility.Maximized);
    }

    fn save(self: *WindowRegistry) void {
        if (self.restoring or !self.restored or self.window.ptr == null or !self.window.isVisible()) return;
        const visibility = self.window.visibility();
        if (visibility != Visibility.Windowed and visibility != Visibility.Maximized and visibility != Visibility.FullScreen) return;
        self.write("visibility", visibility);
        // Preserve normal geometry while the compositor supplies maximized sizes.
        if (visibility != Visibility.Windowed) return;
        self.write("width", self.window.width());
        self.write("height", self.window.height());
        if (!self.wayland) {
            self.write("x", self.window.x());
            self.write("y", self.window.y());
        }
    }
};
