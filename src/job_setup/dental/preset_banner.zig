//! Original dental banner visibility and persistent dismissal preference.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Banner);
const Method = enum(i32) { visibleChanged, qml_close };

pub fn register() !void {
    try Object.register("UI.JobSetup", "DentalPresetModalBannerController");
}

pub fn create(parent: qt.QObject) !qt.QObject {
    return Object.create(parent);
}

pub const Banner = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::DentalPresetModalBannerController";
    object: qt.QObject,
    settings: qt.QSettings,
    transient_visible: bool = true,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("visibleChanged()");
        signal.delete();
        const method = builder.addMethod2("qml_close(bool)", "void");
        method.setParameterNames(allocator, &.{"neverAgain"});
        method.delete();
        const property = builder.addProperty32("visible", "bool", 0);
        property.setReadable(true);
        property.setWritable(true);
        property.setStdCppSet(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Banner {
        const self = try allocator.create(Banner);
        self.* = .{
            .object = object,
            // The original grouped settings constructor names its store
            // explicitly; the desktop's display branding does not change it.
            .settings = qt.QSettings.new10(qt.qsettings_enums.Scope.UserScope, "Formlabs", "PreForm", object),
        };
        self.settings.beginGroup("PresetsVisibility");
        return self;
    }
    pub fn deinit(self: *Banner) void {
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn visible(self: *Banner) bool {
        const fallback = qt.QVariant.new8(true);
        defer fallback.delete();
        const stored = self.settings.value("isVisible", fallback);
        defer stored.delete();
        return self.transient_visible and stored.toBool();
    }
    fn emit(self: *Banner) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.visibleChanged), &args);
    }
    pub fn dispatch(self: *Banner, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            qml.arg(bool, args, 0).* = self.visible();
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 0) {
            self.transient_visible = qml.arg(bool, args, 0).*;
            self.emit(); // Upstream notifies even for repeated assignments.
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .visibleChanged => self.emit(),
                .qml_close => {
                    self.transient_visible = false;
                    self.emit();
                    if (qml.arg(bool, args, 1).*) {
                        const value = qt.QVariant.new8(false);
                        defer value.delete();
                        self.settings.setValue("isVisible", value);
                    }
                },
            }
        }
    }
};
