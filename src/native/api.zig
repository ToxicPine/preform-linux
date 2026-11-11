//! The desktop API object's ownership of the real SDK interface.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native = @import("abi.zig");
const Shared = @import("shared.zig").Shared;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Handle);
extern fn preform_share_api(*Shared, *anyopaque) callconv(.c) bool;

pub const class_name = "PreForm::PreFormApi::QmlPreFormApi";
pub const Reference = struct { library: native.Library, api: Shared };

/// Consumes the factory's unique interface, including on allocation failure.
pub fn shareCreated(object: *anyopaque) !Shared {
    var result: Shared = .{};
    if (!preform_share_api(&result, object)) return error.ApiSharedOwnershipFailed;
    return result;
}

pub fn register() !void {
    try Object.registerUncreatable("LibPreForm.Native", "ApiHandle");
}

pub fn createSingleton(library: native.Library, api: *const Shared) !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    Object.from(object).reference = .{ .library = library, .api = api.clone(library) };
    if (abi.preform_register_native_singleton("LibPreForm", "Api", @ptrCast(object.ptr), null) < 0)
        return error.ApiSingletonRegistrationFailed;
    return object;
}

pub fn retain(object: qt.QObject) !Reference {
    if (!object.inherits(class_name)) return error.ExpectedDesktopApi;
    const reference = Object.from(object).reference orelse return error.DesktopApiUnavailable;
    return .{ .library = reference.library, .api = reference.api.clone(reference.library) };
}

const Handle = struct {
    pub const qt_class_name = class_name;
    reference: ?Reference = null,

    pub fn describe(_: qt.QMetaObjectBuilder) void {}
    pub fn init(_: qt.QObject) !*Handle {
        const self = try allocator.create(Handle);
        self.* = .{};
        return self;
    }
    pub fn deinit(self: *Handle) void {
        if (self.reference) |*reference| reference.api.release(reference.library);
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Handle, _: i32, _: i32, _: qml.Args) !void {}
};
