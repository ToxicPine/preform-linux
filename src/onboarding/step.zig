//! Immutable snapshots of the original tour's page and target presentation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
pub const class_name = "PreForm::UI::Onboarding::OnboardingStepModel";
pub const pointer_name = class_name ++ "*";
pub const Field = enum { title, text, imageUrl, videoUrl, vAlign, arrowDirection, targetItemName, targetHighlight, targetPopupDistance };
pub const Values = [std.enums.values(Field).len]qt.QVariant;
pub const Arrow = enum(i32) { NoArrow, Left, Right };
pub const Highlight = enum(i32) { NoHighlight, Shadow, BoundingBoxShadow };
var enum_types: [2]c_int = @splat(0);

pub fn register() !void {
    inline for (.{ "ArrowDirection", "TargetHighlight" }, 0..) |name, index| {
        enum_types[index] = abi.preform_register_enum_type(class_name ++ "::" ++ name, true);
        if (enum_types[index] <= 0) return error.OnboardingEnumRegistrationFailed;
    }
    try Object.registerUncreatable("UI.Onboarding", "OnboardingStepModel");
}

pub fn enumValue(comptime field: Field, number: i32) qt.QVariant {
    const index = comptime switch (field) {
        .arrowDirection => 0,
        .targetHighlight => 1,
        else => @compileError("Expected onboarding enum field"),
    };
    return qml.variant(enum_types[index], @ptrCast(&number));
}

pub fn create(values: Values) !qt.QObject {
    const object = try Object.create(null);
    const self = Object.from(object);
    for (&self.values, values) |*destination, value| {
        destination.delete();
        destination.* = qt.QVariant.new3(value);
    }
    qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return object;
}

const Step = struct {
    pub const qt_class_name = class_name;
    values: Values,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ .{ "ArrowDirection", Arrow }, .{ "TargetHighlight", Highlight } }) |spec| {
            const enumeration = builder.addEnumerator(spec[0]);
            enumeration.setIsScoped(true);
            inline for (std.enums.values(spec[1])) |value| _ = enumeration.addKey(@tagName(value), @intFromEnum(value));
            enumeration.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty(@tagName(field), switch (field) {
                .imageUrl, .videoUrl => "QUrl",
                .vAlign => "int",
                .arrowDirection => class_name ++ "::ArrowDirection",
                .targetHighlight => class_name ++ "::TargetHighlight",
                .targetPopupDistance => "float",
                else => "QString",
            });
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.setDesignable(true);
            property.setStored(true);
            property.setEnumOrFlag(field == .imageUrl or field == .videoUrl or field == .arrowDirection or field == .targetHighlight);
            property.delete();
        }
    }
    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        for (enum_types) |type_id| if (!abi.preform_set_enum_owner(type_id, @ptrCast(meta.ptr))) return error.OnboardingEnumOwnerRegistrationFailed;
    }
    pub fn init(_: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        for (&self.values) |*value| value.* = qt.QVariant.new();
        return self;
    }
    pub fn deinit(self: *Step) void {
        for (self.values) |value| value.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.ReadProperty) return;
        const value = self.values[@intCast(index)];
        qt.QMetaType.destruct(value.typeId(), args[0].?);
        _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
    }
};
