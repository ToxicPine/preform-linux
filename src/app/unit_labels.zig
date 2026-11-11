//! Original desktop unit labels, translated through Qt on each property read.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Labels);
const labels = [_]struct { name: [:0]const u8, source: [:0]const u8 }{
    .{ .name = "mm", .source = "mm" },
    .{ .name = "um", .source = "µm" },
    .{ .name = "micrometers", .source = "µm" },
    .{ .name = "in_", .source = "in" },
    .{ .name = "mL", .source = "mL" },
    .{ .name = "L", .source = "L" },
    .{ .name = "g", .source = "g" },
    .{ .name = "kg", .source = "kg" },
    .{ .name = "deg", .source = "°" },
};

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "UnitLabels");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("UI", "UnitLabels", @ptrCast(object.ptr), null) < 0)
        return error.UnitLabelsRegistrationFailed;
    return object;
}

const Labels = struct {
    pub const qt_class_name = "PreForm::UI::UnitLabels";

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (labels) |label| {
            const property = builder.addProperty32(label.name, "QString", -1);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(_: qt.QObject) !*Labels {
        return allocator.create(Labels);
    }
    pub fn deinit(self: *Labels) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Labels, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.ReadProperty) return;
        const text = qt.QCoreApplication.translate(allocator, qt_class_name, labels[@intCast(index)].source);
        defer allocator.free(text);
        const value = qt.QVariant.new24(text);
        defer value.delete();
        try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
    }
};
