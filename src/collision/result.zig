//! Immutable collision IDs; the SDK and QML both use real QUuid values.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
pub const Object = qml.Object(Result);
pub const class_name = "PreForm::CollisionDetection::CollisionDetectionResult";
pub const pointer_name = class_name ++ "*";
pub const local_pointer_name = "CollisionDetectionResult*";

pub fn register() !void {
    try Object.registerUncreatable("CollisionDetection", "CollisionDetectionResult");
    const meta = qt.QMetaType.fromName(pointer_name);
    defer meta.delete();
    if (!meta.isValid()) return error.CollisionResultTypeUnavailable;
    qt.QMetaType.registerNormalizedTypedef(local_pointer_name, meta);
}
pub fn create(ids: qt.QVariant, parent: ?qt.QObject) !qt.QObject {
    const object = try Object.create(parent);
    const self = Object.from(object);
    self.ids.delete();
    self.ids = qt.QVariant.new3(ids);
    qt.QJSEngine.setObjectOwnership(object, if (parent != null) qt.qjsengine_enums.ObjectOwnership.CppOwnership else qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return object;
}
pub const Result = struct {
    pub const qt_class_name = class_name;
    ids: qt.QVariant,
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const property = builder.addProperty("modelIds", "QVariantList");
        property.setReadable(true);
        property.setWritable(false);
        property.setConstant(true);
        property.setDesignable(true);
        property.setStored(true);
        property.setEnumOrFlag(true);
        property.delete();
    }
    pub fn init(_: qt.QObject) !*Result {
        const self = try allocator.create(Result);
        const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
        defer meta.delete();
        self.* = .{ .ids = qt.QVariant.new2(meta) };
        return self;
    }
    pub fn deinit(self: *Result) void {
        self.ids.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Result, call: i32, _: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            qt.QMetaType.destruct(qt.qmetatype_enums.Type.QVariantList, args[0].?);
            _ = qt.QMetaType.construct(qt.qmetatype_enums.Type.QVariantList, args[0].?, self.ids.constData());
        }
    }
};
