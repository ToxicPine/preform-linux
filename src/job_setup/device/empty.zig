//! Original hidden information section when no printer is selected.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("info.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);

pub fn register() !void {
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "EmptyDeviceInfoModel");
}
pub fn create(parent: qt.QObject) !*Model {
    return Object.from(try Object.create(parent));
}

pub const Model = struct {
    base: base.Model,

    pub const Base = base.Object;
    pub fn describe(_: qt.QMetaObjectBuilder) void {}
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .base = base.Model.initialize(object) };
        const url = qt.QUrl.new3("qrc:/qt/qml/UI/JobSetup/SidePanel/EmptyDeviceInfoView.qml");
        defer url.delete();
        self.base.component.delete();
        self.base.component = qml.variant(qt.qmetatype_enums.Type.QUrl, @ptrCast(url.ptr));
        return self;
    }
    pub fn deinit(self: *Model) void {
        self.base.release();
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Model, _: i32, _: i32, _: qml.Args) !void {}
};
