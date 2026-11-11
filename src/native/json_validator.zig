//! Use the pinned SDK's schema validator, including its references and diagnostics.
const native_context = @import("context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("abi.zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;

extern fn preform_validate_json(usize, *const anyopaque, [*]const u8, usize, *anyopaque) callconv(.c) c_int;

/// Returns a QString QVariant: empty for valid input, otherwise the SDK's error.
/// The caller owns the returned value. Boundary failures are application errors.
pub fn validate(api: native.Library, map: qt.QVariant, schema: []const u8) !qt.QVariant {
    if (map.typeId() != qt.qmetatype_enums.Type.QVariantMap) return error.ExpectedJsonObject;
    const result = qt.QVariant.new24("");
    errdefer result.delete();
    if (preform_validate_json(api.base, map.constData().?, schema.ptr, schema.len, result.data().?) < 0)
        return error.NativeJsonValidationFailed;
    return result;
}

pub const Validator = struct {
    pub fn register() !void {
        try qml.Object(Validator).register("LibPreForm.Native", "JsonValidator");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("validate(QVariantMap,QString)", "QString");
        method.delete();
    }

    pub fn init(_: qt.QObject) !*Validator {
        return allocator.create(Validator);
    }

    pub fn deinit(self: *Validator) void {
        allocator.destroy(self);
    }

    pub fn dispatch(_: *Validator, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        std.debug.assert(index == 0);
        const map = qml.variant(qt.qmetatype_enums.Type.QVariantMap, args[1].?);
        defer map.delete();
        const name = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
        defer name.delete();
        const schema = name.toString(allocator);
        defer allocator.free(schema);
        const result = try validate(try native_context.library(), map, schema);
        defer result.delete();
        if (args[0]) |destination| {
            qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, destination);
            _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QString, destination, result.constData());
        }
    }
};
