//! The desktop scan workflow's persisted extrusion distance.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Registry);
const Method = enum(i32) { extrudeLength_mmChanged, getExtrudeLength_mm, setExtrudeDistance_mm };

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "ScanToModelRegistry");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "ScanToModelRegistry", @ptrCast(object.ptr), null) < 0)
        return error.ScanToModelRegistryRegistrationFailed;
    return object;
}

const Registry = struct {
    pub const qt_class_name = "PreForm::LibPreForm::ScanToModelRegistry";
    object: qt.QObject,
    settings: qt.QSettings,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("extrudeLength_mmChanged()");
        signal.delete();
        const getter = builder.addMethod2("getExtrudeLength_mm()", "double");
        getter.setConst();
        getter.delete();
        const setter = builder.addMethod2("setExtrudeDistance_mm(double)", "void");
        setter.setParameterNames(allocator, &.{"value"});
        setter.delete();
        const property = builder.addProperty32("extrudeLength_mm", "double", @intFromEnum(Method.extrudeLength_mmChanged));
        property.setReadable(true);
        property.setWritable(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Registry {
        const self = try allocator.create(Registry);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object) };
        self.settings.beginGroup("ScanToModelRegistry");
        return self;
    }
    pub fn deinit(self: *Registry) void {
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn get(self: *Registry) f64 {
        const fallback = qt.QVariant.new9(0);
        defer fallback.delete();
        const value = self.settings.value("extrudeDistance_mm", fallback);
        defer value.delete();
        return value.toDouble();
    }
    fn set(self: *Registry, distance: f64) void {
        const previous = self.get();
        // The original setter uses qFuzzyCompare<double>, including its
        // relative comparison near zero. Keep storage and notifications aligned.
        if (@abs(previous - distance) * 1.0e12 <= @min(@abs(previous), @abs(distance))) return;
        const value = qt.QVariant.new9(distance);
        defer value.delete();
        self.settings.setValue("extrudeDistance_mm", value);
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.extrudeLength_mmChanged), &args);
    }
    pub fn dispatch(self: *Registry, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => if (qml.result(f64, args)) |result| {
                result.* = self.get();
            },
            qt.qobjectdefs_enums.Call.WriteProperty => self.set(qml.arg(f64, args, 0).*),
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => switch (@as(Method, @enumFromInt(index))) {
                .getExtrudeLength_mm => if (qml.result(f64, args)) |result| {
                    result.* = self.get();
                },
                .setExtrudeDistance_mm => self.set(qml.arg(f64, args, 1).*),
                .extrudeLength_mmChanged => {},
            },
            else => {},
        }
    }
};
