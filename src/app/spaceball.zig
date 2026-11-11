//! Linux Spaceball input, retaining the original driver's motion convention.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native = @import("../native/abi.zig");
const native_context = @import("../native/context.zig");
const offsets = @import("server_registry").lifecycle;
const abi = @import("../qt/abi.zig");
const c = @cImport({
    // Bind the official Unix API without importing its optional X11 API.
    @cInclude("spnav_config.h");
    @cUndef("SPNAV_USE_X11");
    @cInclude("spnav.h");
    @cInclude("sys/socket.h");
    @cInclude("errno.h");
});
const allocator = std.heap.c_allocator;
const Object = qml.Object(Manager);
const SetManager = *const fn (?*anyopaque) callconv(.c) void;
const Metacast = *const fn (qt.QObject, [*:0]const u8) callconv(.c) ?*anyopaque;
const Metacall = *const fn (qt.QObject, i32, i32, *?*anyopaque) callconv(.c) i32;
const Motion = *const fn (qt.QObject, *const anyopaque, *const anyopaque) callconv(.c) void;
const Stop = *const fn (qt.QObject) callconv(.c) void;
const Button = *const fn (qt.QObject, u32) callconv(.c) void;

pub fn create() !qt.QObject {
    const library = try native_context.library();
    try Object.registerUncreatable("LibPreForm.Native", "SpaceballManager");
    const object = try Object.create(null);
    library.pointer(SetManager, offsets.spaceball_set_manager)(@ptrCast(object.ptr));
    return object;
}

const Manager = struct {
    pub const qt_class_name = "Morpfer::SpaceballManager";
    object: qt.QObject,
    library: native.Library,
    notifier: ?qt.QSocketNotifier = null,
    buttons: u32 = 0,

    pub fn baseMetaObject() !qt.QMetaObject {
        return .{ .ptr = @ptrCast(@constCast((try native_context.library()).pointer(*const anyopaque, offsets.spaceball_manager_meta))) };
    }
    pub fn baseMetacast(object: qt.QObject, name: [*:0]const u8) ?*anyopaque {
        return Object.from(object).library.pointer(Metacast, offsets.spaceball_manager_cast)(object, name);
    }
    pub fn baseMetacall(object: qt.QObject, call: i32, index: i32, args: *?*anyopaque) i32 {
        return Object.from(object).library.pointer(Metacall, offsets.spaceball_manager_call)(object, call, index, args);
    }
    pub fn newObject() !qt.QObject {
        return .{ .ptr = @ptrCast(abi.preform_spaceball_object(initialize) orelse return error.OutOfMemory) };
    }
    pub fn describe(_: qt.QMetaObjectBuilder) void {}
    pub fn dispatch(_: *Manager, _: i32, _: i32, _: qml.Args) !void {}
    pub fn init(object: qt.QObject) !*Manager {
        const library = try native_context.library();
        const self = try allocator.create(Manager);
        self.* = .{ .object = object, .library = library };
        return self;
    }
    pub fn deinit(self: *Manager) void {
        self.library.pointer(SetManager, offsets.spaceball_set_manager)(null);
        self.close();
        if (self.notifier) |notifier| notifier.delete();
        allocator.destroy(self);
    }
    fn initialize(object: qt.QObject, _: ?*anyopaque, _: [*:0]const u8) callconv(.c) bool {
        const self = Object.from(object);
        if (self.notifier) |notifier| if (notifier.isEnabled()) return true;
        if (c.spnav_open() < 0) return false;
        const notifier = self.notifier orelse new: {
            const value = qt.QSocketNotifier.new4(c.spnav_fd(), qt.qsocketnotifier_enums.Type.Read, object);
            value.onActivated(activated);
            self.notifier = value;
            break :new value;
        };
        notifier.setSocket(c.spnav_fd());
        notifier.setEnabled(true);
        return true;
    }
    fn close(self: *Manager) void {
        if (self.notifier) |notifier| {
            if (!notifier.isEnabled()) return;
            notifier.setEnabled(false);
            _ = c.spnav_close();
        }
    }
    fn activated(notifier: qt.QSocketNotifier, descriptor: qt.QSocketDescriptor, _: i32) callconv(.c) void {
        // The binding allocates the descriptor passed to this signal callback.
        defer descriptor.delete();
        const self = Object.from(notifier.parent());
        var event: c.spnav_event = undefined;
        while (c.spnav_poll_event(&event) > 0) switch (event.type) {
            c.SPNAV_EVENT_MOTION => self.motion(.{ event.motion.x, event.motion.y, event.motion.z, event.motion.rx, event.motion.ry, event.motion.rz }),
            c.SPNAV_EVENT_BUTTON => {
                if (event.button.bnum < 0 or event.button.bnum >= 32) continue;
                const mask = @as(u32, 1) << @as(u5, @intCast(event.button.bnum));
                if (event.button.press != 0) self.buttons |= mask else self.buttons &= ~mask;
                self.library.pointer(Button, offsets.spaceball_button)(self.object, self.buttons);
            },
            else => {},
        };
        // libspnav returns zero both for no pending event and for EOF. Disable
        // the notifier on disconnection so it cannot spin on a readable EOF.
        var byte: u8 = undefined;
        const received = c.recv(c.spnav_fd(), &byte, 1, c.MSG_PEEK | c.MSG_DONTWAIT);
        const failure = c.__errno_location().*;
        if (received == 0 or (received < 0 and failure != c.EAGAIN and failure != c.EINTR)) {
            self.close();
            self.library.pointer(Stop, offsets.spaceball_stop)(self.object);
            if (self.buttons != 0) {
                self.buttons = 0;
                self.library.pointer(Button, offsets.spaceball_button)(self.object, 0);
            }
        }
    }
    fn motion(self: *Manager, axes: [6]i32) void {
        if (std.mem.allEqual(i32, &axes, 0)) {
            self.library.pointer(Stop, offsets.spaceball_stop)(self.object);
            return;
        }
        const rotation_scale: f32 = 0.0002;
        const a = @as(f32, @floatFromInt(axes[4])) * rotation_scale;
        const b = @as(f32, @floatFromInt(axes[5])) * -rotation_scale;
        const d = @as(f32, @floatFromInt(axes[3])) * -rotation_scale;
        const sa = @sin(a);
        const ca = @cos(a);
        const sb = @sin(b);
        const cb = @cos(b);
        const sd = @sin(d);
        const cd = @cos(d);
        // The Mac driver constructs these matrix columns. Qt's fromAxes
        // delegates to the same fromRotationMatrix implementation.
        const x = qt.QVector3D.new5(cb * ca, sb * sd * ca - cd * sa, sd * sa + sb * cd * ca);
        defer x.delete();
        const y = qt.QVector3D.new5(cb * sa, cd * ca + sb * sd * sa, sb * cd * sa - sd * ca);
        defer y.delete();
        const z = qt.QVector3D.new5(-sb, sd * cb, cd * cb);
        defer z.delete();
        const rotation = qt.QQuaternion.fromAxes(x, y, z);
        defer rotation.delete();
        const translation = qt.QVector3D.new5(@as(f32, @floatFromInt(axes[0])) * 0.04, @as(f32, @floatFromInt(axes[2])) * 0.04, @as(f32, @floatFromInt(axes[1])) * -0.04);
        defer translation.delete();
        self.library.pointer(Motion, offsets.spaceball_motion)(self.object, @ptrCast(rotation.ptr), @ptrCast(translation.ptr));
    }
};
