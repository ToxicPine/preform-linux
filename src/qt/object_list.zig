//! Distinct Qt sequences retaining their actual QObject element metadata.
const qt = @import("libqt6zig");
extern fn preform_qobject_sequence_type([*:0]const u8, [*:0]const u8) callconv(.c) c_int;
extern fn preform_qobject_sequence([*:0]const u8, [*:0]const u8, *const anyopaque, *anyopaque) callconv(.c) c_int;

pub fn List(comptime class_name: [:0]const u8) type {
    return struct {
        pub const name = "QList<" ++ class_name ++ "*>";
        const element_name = class_name ++ "*";

        pub fn register() !void {
            if (preform_qobject_sequence_type(name, element_name) <= 0)
                return error.QObjectSequenceTypeUnavailable;
        }
        pub fn fromObjects(objects: []const qt.QVariant) !qt.QVariant {
            const values = qt.QVariant.new20(@constCast(objects));
            defer values.delete();
            const result = qt.QVariant.new();
            errdefer result.delete();
            if (preform_qobject_sequence(name, element_name, values.constData().?, @ptrCast(result.ptr)) != 1)
                return error.QObjectSequenceConstructionFailed;
            return result;
        }
    };
}
