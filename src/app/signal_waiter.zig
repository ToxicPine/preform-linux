//! Original modal signal wait, using Qt's nested event loop.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Waiter);
const Method = enum(i32) { wait, release };

pub fn register() !void {
    try Object.register("EventLoop", "SignalWaiter");
}
const Frame = struct {
    owner: ?*Waiter,
    previous: ?*Frame,
    loop: qt.QEventLoop,
};
const Waiter = struct {
    pub const qt_class_name = "PreForm::SignalWaiter";
    object: qt.QObject,
    active: ?*Frame = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ "()", "void");
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Waiter {
        const self = try allocator.create(Waiter);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Waiter) void {
        var active = self.active;
        while (active) |frame| {
            // An event processed by wait() can destroy its QObject. Frames
            // own their loops and must not dereference that QObject afterward.
            frame.owner = null;
            frame.loop.quit();
            active = frame.previous;
        }
        allocator.destroy(self);
    }
    fn wait(self: *Waiter) void {
        var frame: Frame = .{ .owner = self, .previous = self.active, .loop = qt.QEventLoop.new() };
        self.active = &frame;
        defer {
            // Restore an outer wait too; the original clears its pointer and
            // leaves an outer nested wait unable to receive release().
            if (frame.owner) |owner| owner.active = frame.previous;
            frame.loop.delete();
        }
        _ = frame.loop.exec1(qt.qeventloop_enums.ProcessEventsFlag.ExcludeUserInputEvents);
    }
    pub fn dispatch(self: *Waiter, call: i32, local: i32, _: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(local))) {
            .wait => self.wait(),
            // A release before wait is intentionally not latched, as upstream.
            .release => if (self.active) |frame| frame.loop.quit(),
        }
    }
};
