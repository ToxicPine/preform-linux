//! Versioned announcement preferences, independent of the application version.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(AnnouncementRegistry);
const Method = enum(i32) { shouldShowNewInPreFormDialog, setNeverShowAgain };
// The pinned stable desktop seeds new installations with announcement 73.
const current_announcement: i32 = 73;
const announcement_key = "neverShowCurrentAnnouncementAgain";

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "WhatsNewRegistryObject");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "WhatsNewRegistry", @ptrCast(object.ptr), null) < 0)
        return error.AnnouncementRegistryRegistrationFailed;
    return object;
}

const AnnouncementRegistry = struct {
    pub const qt_class_name = "PreForm::LibPreForm::WhatsNewRegistry";
    settings: qt.QSettings,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ "()", if (method == .shouldShowNewInPreFormDialog) "bool" else "void");
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*AnnouncementRegistry {
        const self = try allocator.create(AnnouncementRegistry);
        self.* = .{ .settings = qt.QSettings.new14(object) };
        self.settings.beginGroup("PreFormAnnouncementRegistry");
        inline for (.{ .{ announcement_key, current_announcement }, .{ "neverShowCurrentBetaAnnouncementAgain", 4 } }) |entry| {
            if (!self.settings.contains(entry[0])) {
                const value = qt.QVariant.new4(entry[1]);
                defer value.delete();
                self.settings.setValue(entry[0], value);
            }
        }
        return self;
    }
    pub fn deinit(self: *AnnouncementRegistry) void {
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *AnnouncementRegistry, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .shouldShowNewInPreFormDialog => if (qml.result(bool, args)) |result| {
                const previous = self.settings.value2(announcement_key);
                defer previous.delete();
                result.* = self.settings.contains(announcement_key) and previous.toInt() < current_announcement;
            },
            .setNeverShowAgain => {
                const value = qt.QVariant.new4(current_announcement);
                defer value.delete();
                self.settings.setValue(announcement_key, value);
            },
        }
    }
};
