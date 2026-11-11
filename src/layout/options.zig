//! The desktop's editable layout values; task construction remains in the SDK.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Options);
const Call = qt.qobjectdefs_enums.Call;

pub const Values = struct {
    modelSpacing: f64 = 2,
    distanceFromWall: f64 = 5,
    allowIntersectingSupports: bool = false,
    lockModelRotation: bool = false,
    optimizeForBP2: bool = false,
    packingMode: i32 = 0,
};

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "AutoLayoutOptions");
    try Object.alias("LibPreForm", "AutoLayoutOptions");
}
pub fn create(parent: qt.QObject) !qt.QObject {
    return Object.create(parent);
}
pub fn values(object: qt.QObject) Values {
    return Object.from(object).values;
}
pub fn assign(object: qt.QObject, replacement: Values) void {
    const self = Object.from(object);
    if (std.meta.eql(self.values, replacement)) return;
    self.values = replacement;
    var args = [_]?*anyopaque{null};
    Object.emit(object, 0, &args);
}

const Options = struct {
    pub const qt_class_name = "PreForm::LibPreForm::AutoLayoutOptions";
    object: qt.QObject,
    values: Values = .{},

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("changed()");
        signal.delete();
        inline for (std.meta.fields(Values)) |field| {
            const property = builder.addProperty32(field.name, switch (field.type) {
                f64 => "double",
                bool => "bool",
                i32 => "int",
                else => @compileError("Unexpected layout option type"),
            }, 0);
            property.setReadable(true);
            property.setWritable(true);
            property.setStdCppSet(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Options {
        const self = try allocator.create(Options);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Options) void {
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Options, call: i32, index: i32, args: qml.Args) !void {
        inline for (std.meta.fields(Values), 0..) |field, position| {
            if (index == position) {
                if (call == Call.ReadProperty) {
                    if (qml.result(field.type, args)) |result| result.* = @field(self.values, field.name);
                } else if (call == Call.WriteProperty) {
                    const value = qml.arg(field.type, args, 0).*;
                    if (@field(self.values, field.name) == value) return;
                    var next = self.values;
                    @field(next, field.name) = value;
                    assign(self.object, next);
                }
                return;
            }
        }
    }
};
