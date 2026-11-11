//! QObject ownership changes used by the original dialog layouts.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Parenting);
const Method = enum(i32) { setQObjectParent };

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "SetQObjectParent");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("UI", "SetQObjectParent", @ptrCast(object.ptr), null) < 0)
        return error.ParentingSingletonRegistrationFailed;
    return object;
}

const Parenting = struct {
    pub const qt_class_name = "PreForm::UI::SetQObjectParent";

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addSlot("setQObjectParent(QObject*,QObject*)");
        method.setParameterNames(allocator, &.{ "o", "parent" });
        method.delete();
    }
    pub fn init(_: qt.QObject) !*Parenting {
        return allocator.create(Parenting);
    }
    pub fn deinit(self: *Parenting) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Parenting, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .setQObjectParent => {
                const child = qml.arg(?*anyopaque, args, 1).* orelse return error.NullParentedObject;
                const parent = qml.arg(?*anyopaque, args, 2).*;
                const object = qt.QObject{ .ptr = @ptrCast(child) };
                object.setParent(qt.QObject{ .ptr = @ptrCast(parent) });
            },
        }
    }
};
