//! Original desktop scoped-log lifecycle, delegated to the pinned native SDK.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Logger);
extern fn preform_scoped_logger_create(usize, *const anyopaque, *const anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_scoped_logger_destroy(usize, ?*anyopaque) callconv(.c) void;
extern fn preform_scoped_logger_event(usize, *anyopaque, c_int, ?*const anyopaque, *const anyopaque) callconv(.c) bool;

pub fn register() !void {
    try Object.register("SLog", "ScopedSLogger");
}

pub const Logger = struct {
    object: qt.QObject,
    /// The SDK image that created `native`; it stays loaded until process exit.
    base: ?usize = null,
    native: ?*anyopaque = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        for ([_][:0]const u8{
            "start(QString,QVariantMap)", "start(QString)",
            "step(QString,QVariantMap)",  "step(QString)",
            "succeeded(QVariantMap)",     "succeeded()",
            "failed(QVariantMap)",        "failed()",
            "canceled(QVariantMap)",      "canceled()",
        }) |signature| {
            const method = builder.addMethod2(signature, "void");
            method.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Logger {
        const self = try allocator.create(Logger);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Logger) void {
        self.reset();
        allocator.destroy(self);
    }
    fn reset(self: *Logger) void {
        if (self.base) |base| preform_scoped_logger_destroy(base, self.native);
        self.native = null;
    }
    pub fn dispatch(self: *Logger, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod or index < 0 or index >= 10) return;
        const operation = @divTrunc(index, 2);
        if (operation != 0 and self.native == null) return;
        const properties = if (@mod(index, 2) == 0)
            qml.variant(qt.qmetatype_enums.Type.QVariantMap, args[if (operation <= 1) @as(usize, 2) else 1].?)
        else blk: {
            const map_type = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
            defer map_type.delete();
            break :blk qt.QVariant.new2(map_type);
        };
        defer properties.delete();
        if (operation == 0) {
            // Upstream closes a previous scope before replacing it, even if
            // callers restart without an explicit terminal event.
            self.reset();
            const library = (try native_context.get()).library;
            self.base = library.base;
            self.native = preform_scoped_logger_create(library.base, args[1].?, properties.constData().?) orelse return error.NativeScopedLoggerCreationFailed;
        } else {
            const event: c_int = switch (operation) {
                1 => 1,
                2 => 2,
                3 => 3,
                4 => 5,
                else => unreachable,
            };
            if (!preform_scoped_logger_event(self.base.?, self.native.?, event, if (operation == 1) args[1] else null, properties.constData().?)) return error.NativeScopedLoggerEventFailed;
            if (operation != 1) self.reset();
        }
    }
};
