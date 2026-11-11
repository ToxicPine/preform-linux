//! Desktop view toggles, sharing the original persistent settings and defaults.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Preferences);
const Field = struct {
    name: [:0]const u8,
    setter: [:0]const u8,
    getter: [:0]const u8,
    toggle: bool = false,
    argument: [:0]const u8 = "show",
};
const fields = [_]Field{
    .{ .name = "showSidePanel", .setter = "setShowSidePanel", .getter = "getShowSidePanel" },
    .{ .name = "showPrintDetailsOverlay", .setter = "togglePrintDetailsLocation", .getter = "getShowPrintDetailsOverlay", .toggle = true },
    .{ .name = "showSeamline", .setter = "setShowSeamline", .getter = "getShowSeamline" },
    .{ .name = "manipulatorShowScale", .setter = "setManipulatorShowScale", .getter = "getManipulatorShowScale" },
    .{ .name = "manipulatorShowOrientation", .setter = "setManipulatorShowOrientation", .getter = "getManipulatorShowOrientation" },
    .{ .name = "manipulatorShowTranslation", .setter = "setManipulatorShowTranslation", .getter = "getManipulatorShowTranslation" },
    .{ .name = "enableJobLabel", .setter = "setEnableJobLabel", .getter = "getEnableJobLabel", .argument = "enable" },
    .{ .name = "showBuildVolumeList", .setter = "setShowBuildVolumeList", .getter = "getShowBuildVolumeList" },
    .{ .name = "showBuildVolumeOverlay", .setter = "setShowBuildVolumeOverlay", .getter = "getShowBuildVolumeOverlay" },
};

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "PreferencesRegistry");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "PreferencesRegistry", @ptrCast(object.ptr), null) < 0)
        return error.ViewPreferencesRegistrationFailed;
    return object;
}

const Preferences = struct {
    pub const qt_class_name = "PreForm::LibPreForm::LibPreFormPreferencesRegistry";
    object: qt.QObject,
    settings: qt.QSettings,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (fields) |field| {
            const signal = builder.addSignal(field.name ++ "Changed()");
            signal.delete();
        }
        inline for (fields) |field| {
            const setter = builder.addMethod2(field.setter ++ (if (field.toggle) "()" else "(bool)"), "void");
            if (!field.toggle) setter.setParameterNames(allocator, &.{field.argument});
            setter.delete();
            const getter = builder.addMethod2(field.getter ++ "()", "bool");
            getter.setConst();
            getter.delete();
        }
        inline for (fields, 0..) |field, index| {
            const property = builder.addProperty32(field.name, "bool", index);
            property.setReadable(true);
            property.setWritable(true);
            property.setStdCppSet(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Preferences {
        const self = try allocator.create(Preferences);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object) };
        self.settings.beginGroup("PreferencesRegistry");
        return self;
    }
    pub fn deinit(self: *Preferences) void {
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn read(self: *Preferences, index: usize) bool {
        const fallback = qt.QVariant.new8(true);
        defer fallback.delete();
        const value = self.settings.value(fields[index].name, fallback);
        defer value.delete();
        return value.toBool();
    }
    fn write(self: *Preferences, index: usize, value: bool) void {
        if (self.read(index) == value) return;
        const stored = qt.QVariant.new8(value);
        defer stored.delete();
        self.settings.setValue(fields[index].name, stored);
        self.emit(index);
    }
    fn emit(self: *Preferences, index: usize) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intCast(index), &args);
    }
    pub fn dispatch(self: *Preferences, call: i32, index: i32, args: qml.Args) !void {
        const position: usize = @intCast(index);
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => if (qml.result(bool, args)) |result| {
                result.* = self.read(position);
            },
            qt.qobjectdefs_enums.Call.WriteProperty => self.write(position, qml.arg(bool, args, 0).*),
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => {
                if (position < fields.len) return self.emit(position);
                const method = position - fields.len;
                const field = method / 2;
                if (method % 2 == 1) {
                    if (qml.result(bool, args)) |result| result.* = self.read(field);
                } else self.write(field, if (fields[field].toggle) !self.read(field) else qml.arg(bool, args, 1).*);
            },
            else => {},
        }
    }
};
