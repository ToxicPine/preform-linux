//! Immutable hardware/material row consumed by the original printer-group panel.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Category);
const fields = .{
    .{ "machineTypeId", "PreForm::MachineTypeId" },
    .{ "productName", "PreForm::ProductName" },
    .{ "availableMaterials", "QStringList" },
    .{ "deviceCount", "int" },
};

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "FleetDeviceCategoryModel");
}
pub fn create(parent: qt.QObject, id: qt.QVariant, product: qt.QVariant, materials: qt.QVariant, count: i32) !*Category {
    if (!std.mem.eql(u8, id.typeName(), fields[0][1])) return error.ExpectedNativeMachineTypeId;
    if (!std.mem.eql(u8, product.typeName(), fields[1][1])) return error.ExpectedNativeProductName;
    if (materials.typeId() != qt.qmetatype_enums.Type.QStringList) return error.ExpectedFleetMaterialNames;
    if (count < 0) return error.InvalidFleetDeviceCount;
    const object = try Object.create(parent);
    const self = Object.from(object);
    const number = qt.QVariant.new4(count);
    defer number.delete();
    for (&self.values, [_]qt.QVariant{ id, product, materials, number }) |*value, source| {
        value.delete();
        value.* = qt.QVariant.new3(source);
    }
    return self;
}

pub const Category = struct {
    object: qt.QObject,
    values: [fields.len]qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (fields) |field| {
            const meta = qt.QMetaType.fromName(field[1]);
            defer meta.delete();
            const property = builder.addProperty4(field[0], field[1], meta, -1);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Category {
        const self = try allocator.create(Category);
        self.object = object;
        for (&self.values) |*value| value.* = qt.QVariant.new();
        return self;
    }
    pub fn deinit(self: *Category) void {
        for (self.values) |value| value.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Category, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.ReadProperty or index < 0 or index >= fields.len) return;
        const value = self.values[@intCast(index)];
        qt.QMetaType.destruct(value.typeId(), args[0].?);
        _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
    }
};
