//! Original volume-menu state and notification order over the live SDK project.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Field = enum(i32) { projectInfoProvider, buildVolumeIndex, isActive, buildVolumeName };
const Signal = enum(i32) { projectInfoProviderChanged, buildVolumeIndexChanged, isActiveChanged, buildVolumeNameChanged, renameRequested };
const Method = enum(i32) {
    handleBuildVolumeModified = std.enums.values(Signal).len,
    handleBuildVolumeCountChanged,
    handleActiveBVChanged,
    rename,
    providerDestroyed,
};

pub fn register() !void {
    try Object.register("UI", "BuildVolumeMenuController");
}

const Controller = struct {
    pub const qt_class_name = "PreForm::UI::BuildVolumeMenuController";
    object: qt.QObject,
    provider: ?qt.QObject = null,
    index: i32 = -1,
    active: bool = false,
    name: qt.QVariant,
    connections: [5]?qt.QMetaObject__Connection = @splat(null),

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ if (signal == .renameRequested) "(int)" else "()");
            if (signal == .renameRequested) descriptor.setParameterNames(allocator, &.{"index"});
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ if (method == .handleBuildVolumeModified) "(int)" else "()";
            const descriptor = if (method == .rename) builder.addMethod2(signature, "void") else builder.addSlot(signature);
            if (method != .rename) descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            if (method == .handleBuildVolumeModified) descriptor.setParameterNames(allocator, &.{"index"});
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const writable = field == .projectInfoProvider or field == .buildVolumeIndex;
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .projectInfoProvider => "PreForm::ProjectInfoProvider*",
                .buildVolumeIndex => "int",
                .isActive => "bool",
                .buildVolumeName => "QString",
            }, @intFromEnum(field));
            descriptor.setReadable(true);
            descriptor.setWritable(writable);
            descriptor.setStdCppSet(writable);
            descriptor.setEnumOrFlag(field == .projectInfoProvider);
            descriptor.setFinal(true);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object, .name = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        self.disconnect();
        self.name.delete();
        allocator.destroy(self);
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{ null, @ptrCast(&self.index) };
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn disconnect(self: *Controller) void {
        for (&self.connections) |*entry| {
            if (entry.*) |connection| {
                _ = qt.QObject.disconnect5(connection);
                connection.delete();
            }
            entry.* = null;
        }
    }
    fn setProvider(self: *Controller, next: ?qt.QObject) !void {
        if (next) |provider| {
            if (!provider.inherits("PreForm::ProjectInfoProvider")) return error.ExpectedProjectInfoProvider;
        }
        if ((if (self.provider) |value| value.ptr else null) == (if (next) |value| value.ptr else null)) return;
        self.disconnect();
        self.provider = next;
        if (next) |provider| self.connections = .{
            qt.QObject.connect(provider, "2buildVolumeModified(int)", self.object, "1handleBuildVolumeModified(int)"),
            qt.QObject.connect(provider, "2buildVolumeDataChanged(int)", self.object, "1handleBuildVolumeModified(int)"),
            qt.QObject.connect(provider, "2buildVolumeCountChanged()", self.object, "1handleBuildVolumeCountChanged()"),
            qt.QObject.connect(provider, "2activeBuildVolumeIndexChanged()", self.object, "1handleActiveBVChanged()"),
            qt.QObject.connect(provider, "2destroyed(QObject*)", self.object, "1providerDestroyed()"),
        };
        try self.refresh();
        self.emit(.projectInfoProviderChanged);
    }
    fn refresh(self: *Controller) !void {
        const next_name = qt.QVariant.new24("");
        defer next_name.delete();
        var next_active = false;
        if (self.provider) |provider| {
            const count = provider.property("buildVolumeCount");
            defer count.delete();
            if (self.index >= 0 and self.index < count.toInt()) {
                const active = provider.property("activeBuildVolumeIndex");
                defer active.delete();
                next_active = self.index == active.toInt();
                const library = try native_context.library();
                const project = library.function(.project_context)(@ptrCast(provider.ptr));
                const storage = next_name.data().?;
                qt.QMetaType.destruct(qt.qmetatype_enums.Type.QString, storage);
                library.function(.build_volume_display_name)(storage, project, @intCast(self.index));
            }
        }
        // The original publishes derived fields before the input notification.
        if (self.active != next_active) {
            self.active = next_active;
            self.emit(.isActiveChanged);
        }
        const string_type = self.name.metaType();
        defer string_type.delete();
        if (!string_type.equals(self.name.constData(), next_name.constData())) {
            self.name.delete();
            self.name = qt.QVariant.new3(next_name);
            self.emit(.buildVolumeNameChanged);
        }
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .projectInfoProvider => qml.arg(?*anyopaque, args, 0).* = if (self.provider) |provider| @ptrCast(provider.ptr) else null,
                .buildVolumeIndex => qml.arg(i32, args, 0).* = self.index,
                .isActive => qml.arg(bool, args, 0).* = self.active,
                .buildVolumeName => try qml.store(args[0], qt.qmetatype_enums.Type.QString, self.name),
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .projectInfoProvider => {
                    const pointer = qml.arg(?*anyopaque, args, 0).*;
                    try self.setProvider(if (pointer) |value| .{ .ptr = @ptrCast(value) } else null);
                },
                .buildVolumeIndex => {
                    const next = qml.arg(i32, args, 0).*;
                    if (self.index == next) return;
                    self.index = next;
                    try self.refresh();
                    self.emit(.buildVolumeIndexChanged);
                },
                else => {},
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (index < std.enums.values(Signal).len) return;
            switch (@as(Method, @enumFromInt(index))) {
                .handleBuildVolumeModified => if (qml.arg(i32, args, 1).* == self.index) {
                    try self.refresh();
                },
                .handleBuildVolumeCountChanged, .handleActiveBVChanged => try self.refresh(),
                .rename => self.emit(.renameRequested),
                // QPointer-style invalidation leaves cached fields unchanged.
                .providerDestroyed => {
                    self.provider = null;
                    self.disconnect();
                },
            }
        }
    }
};
