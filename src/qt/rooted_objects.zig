//! Native QObjects kept alive for QML by one owning controller.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;

pub const RootedObjects = struct {
    objects: std.ArrayList(qt.QObject) = .empty,
    wrappers: std.ArrayList(qt.QJSValue) = .empty,

    /// Makes `object` a C++-owned child of `owner` in its QML context, and
    /// deletes it when it cannot be adopted. Native scene properties and tasks
    /// create JS arrays through qjsEngine(this): an engine wrapper stays rooted
    /// for the object's lifetime, as a QQmlContext alone does not associate one.
    pub fn adopt(self: *RootedObjects, owner: qt.QObject, object: qt.QObject) !qt.QObject {
        errdefer object.delete();
        try self.objects.ensureUnusedCapacity(allocator, 1);
        try self.wrappers.ensureUnusedCapacity(allocator, 1);
        const context = qt.QQmlEngine.contextForObject(owner);
        if (context.ptr == null) return error.QmlContextUnavailable;
        if (qt.QQmlEngine.contextForObject(object).ptr == null) qt.QQmlEngine.setContextForObject(object, context);
        self.wrappers.appendAssumeCapacity(context.engine().newQObject(object));
        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.CppOwnership);
        object.setParent(owner);
        self.objects.appendAssumeCapacity(object);
        return object;
    }

    /// Deletes every adopted object and its wrapper.
    pub fn clear(self: *RootedObjects) void {
        for (self.objects.items) |object| object.delete();
        self.objects.clearRetainingCapacity();
        for (self.wrappers.items) |wrapper| wrapper.delete();
        self.wrappers.clearRetainingCapacity();
    }

    /// Objects that were not cleared die with their owner.
    pub fn deinit(self: *RootedObjects) void {
        for (self.wrappers.items) |wrapper| wrapper.delete();
        self.objects.deinit(allocator);
        self.wrappers.deinit(allocator);
    }
};
