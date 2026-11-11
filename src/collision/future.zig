//! Worker-owned result state and Qt-thread publication with snapshot copies.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const result = @import("result.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Future);
pub const class_name = "PreForm::CollisionDetection::U_CollisionDetectionResult";
pub const pointer_name = class_name ++ "*";
const Signal = enum(i32) { dataChanged, isFinishedChanged };
const Method = enum(i32) { getDataCopy = std.enums.values(Signal).len, publish };
const Field = enum(i32) { data, isFinished };
extern fn preform_collision_state() callconv(.c) ?*anyopaque;
extern fn preform_collision_release(*anyopaque) callconv(.c) void;
extern fn preform_collision_read(*anyopaque, *u64, *anyopaque) callconv(.c) c_int;
extern fn preform_collision_assign(*anyopaque, *const anyopaque) callconv(.c) c_int;
pub extern fn preform_collision_task(usize, ?*const anyopaque, *anyopaque, qt.QObject) callconv(.c) ?*anyopaque;

pub fn create() !qt.QObject {
    const object = try Object.create(null);
    qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return object;
}
pub const Future = struct {
    pub const qt_class_name = class_name;
    object: qt.QObject,
    state: *anyopaque,
    revision: u64 = 0,
    data: ?qt.QObject = null,
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        const method = builder.addMethod2("getDataCopy()", result.local_pointer_name);
        method.delete();
        const publish_method = builder.addSlot("publish()");
        publish_method.setAccess(qt.qmetaobject_enums.Access.Private);
        publish_method.delete();
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), if (field == .data) result.local_pointer_name else "bool", @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(field == .data);
            property.setEnumOrFlag(field == .data);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        inline for (std.enums.values(Signal)) |signal| {
            if (!abi.preform_set_private_signal(@ptrCast(meta.ptr), @tagName(signal) ++ "()")) return error.CollisionSignalAccessFailed;
        }
    }
    pub fn init(object: qt.QObject) !*Future {
        const self = try allocator.create(Future);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .state = preform_collision_state() orelse return error.CollisionStateAllocationFailed };
        return self;
    }
    pub fn deinit(self: *Future) void {
        preform_collision_release(self.state);
        // The QObject parent owns the current C++-owned result.
        allocator.destroy(self);
    }
    fn sync(self: *Future) !void {
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
        defer meta.delete();
        const ids = qt.QVariant.new2(meta);
        defer ids.delete();
        switch (preform_collision_read(self.state, &self.revision, ids.data().?)) {
            0 => return,
            1 => {},
            else => return error.CollisionResultReadFailed,
        }
        const snapshot = try result.create(ids, self.object);
        if (self.data) |old| old.delete();
        self.data = snapshot;
    }
    fn notify(self: *Future) !void {
        try self.sync();
        inline for (std.enums.values(Signal)) |signal| {
            var arguments = [_]?*anyopaque{null};
            Object.emit(self.object, @intFromEnum(signal), &arguments);
        }
    }
    pub fn dispatch(self: *Future, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            try self.sync();
            switch (@as(Field, @enumFromInt(index))) {
                .data => qml.arg(?*anyopaque, args, 0).* = if (self.data) |value| @ptrCast(value.ptr) else null,
                .isFinished => qml.arg(bool, args, 0).* = self.data != null,
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const pointer = qml.arg(?*anyopaque, args, 0).* orelse return error.NullCollisionResult;
            const object = qt.QObject{ .ptr = @ptrCast(pointer) };
            if (!object.inherits(result.class_name)) return error.ExpectedCollisionResult;
            const ids = result.Object.from(object).ids;
            if (preform_collision_assign(self.state, ids.constData().?) != 1) return error.CollisionResultAssignmentFailed;
            try self.notify();
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |_| {
                Object.emit(self.object, index, args[0..1]);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .publish => try self.notify(),
                .getDataCopy => {
                    try self.sync();
                    const source = self.data orelse return error.UnfinishedCollisionResult;
                    const copy = try result.create(result.Object.from(source).ids, null);
                    qml.arg(?*anyopaque, args, 0).* = @ptrCast(copy.ptr);
                },
            }
        }
    }
};
