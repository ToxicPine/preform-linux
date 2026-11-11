//! Live printer-group details, captured on the SDK queue's state notifications.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const abi = @import("../../qt/abi.zig");
const base = @import("info.zig");
const data = @import("data.zig");
const categories = @import("fleet_categories.zig");
const native_context = @import("../../native/context.zig");
const Shared = @import("../../native/shared.zig").Shared;
const Library = @import("../../native/abi.zig").Library;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Method = enum(i32) { dataChanged, on_printerInformationChanged, providerDestroyed };
const Field = enum(i32) { deviceCategories, fleetGroupLink };

pub fn register() !void {
    try data.registerTypes();
    try base.register();
    try @import("fleet_category.zig").register();
    const input = qt.QVariant.new20(&.{});
    defer input.delete();
    const list = try abi.objectList(input);
    defer list.delete();
    try Object.registerUncreatable("UI.JobSetup", "FleetDeviceInfoModel");
}
pub fn create(parent: qt.QObject, provider: qt.QObject, queue: qt.QObject) !*Model {
    if (!queue.inherits("PreForm::CloudQueue::Device::CloudQueueRemoteDevice")) return error.ExpectedCloudQueue;
    const library = try native_context.library();
    var retained = try data.retain(provider, queue);
    defer retained.release(library);
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    self.queue = retained;
    self.library = library;
    retained = .{};
    self.provider = provider;
    try self.capture();
    self.connections = .{
        qt.QObject.connect(queue, "2stateChanged()", object, "1on_printerInformationChanged()"),
        qt.QObject.connect(provider, "2destroyed(QObject*)", object, "1providerDestroyed()"),
    };
    return self;
}

pub const Model = struct {
    base: base.Model,
    queue: Shared = .{},
    // QML may outlive the configured native context; release with the
    // library that issued the reference.
    library: ?Library = null,
    provider: qt.QObject = .{ .ptr = null },
    connections: [2]?qt.QMetaObject__Connection = @splat(null),
    captured: categories.Snapshot,
    group_id: qt.QVariant,

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |name| {
            const signature = @tagName(name) ++ "()";
            const method = if (name == .dataChanged) builder.addSignal(signature) else builder.addSlot(signature);
            if (name != .dataChanged) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (std.enums.values(Field)) |name| {
            const meta = qt.QMetaType.fromName(if (name == .deviceCategories) "QList<QObject*>" else "QString");
            defer meta.delete();
            const property = builder.addProperty4(@tagName(name), if (name == .deviceCategories) "QList<QObject*>" else "QString", meta, if (name == .deviceCategories) @intFromEnum(Method.dataChanged) else -1);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(name == .fleetGroupLink);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .base = base.Model.initialize(object), .captured = categories.Snapshot.empty(), .group_id = qt.QVariant.new24("") };
        self.base.visible = true;
        const title = qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::FleetDeviceInfoModel", "Printer Group Details");
        defer allocator.free(title);
        self.base.title.delete();
        self.base.title = qt.QVariant.new24(title);
        const url = qt.QUrl.new3("qrc:/qt/qml/UI/JobSetup/SidePanel/FleetDeviceInfoView.qml");
        defer url.delete();
        self.base.component.delete();
        self.base.component = qml.variant(qt.qmetatype_enums.Type.QUrl, @ptrCast(url.ptr));
        return self;
    }
    pub fn deinit(self: *Model) void {
        for (self.connections) |entry| if (entry) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        };
        self.captured.deinit();
        self.group_id.delete();
        if (self.library) |library| self.queue.release(library);
        self.base.release();
        allocator.destroy(self);
    }
    fn source(self: *Model) !qt.QObject {
        return .{ .ptr = @ptrCast(self.queue.object orelse return error.DeviceInformationNotInitialized) };
    }
    fn capture(self: *Model) !void {
        const state = try data.queueState(try self.source());
        defer state.delete();
        const id = try data.queueGroupId(state);
        errdefer id.delete();
        const membership = try data.queueMembership(state);
        defer membership.delete();
        const next = if (self.provider.ptr != null) try categories.collect(self.provider, membership) else categories.Snapshot.empty();
        self.captured.deinit();
        self.group_id.delete();
        self.captured = next;
        self.group_id = id;
    }
    fn read(self: *Model, field: Field) !qt.QVariant {
        _ = try self.source();
        return switch (field) {
            .fleetGroupLink => base.groupLink(self.group_id),
            .deviceCategories => value: {
                const rows = try self.captured.models(self.base.object);
                defer rows.delete();
                break :value try abi.objectList(rows);
            },
        };
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = try self.read(std.enums.fromInt(Field, index) orelse return);
            defer value.delete();
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (std.enums.fromInt(Method, index) orelse return) {
            .dataChanged, .on_printerInformationChanged => |method| {
                if (method == .on_printerInformationChanged) try self.capture();
                var signal_args = [_]?*anyopaque{null};
                Object.emit(self.base.object, @intFromEnum(Method.dataChanged), &signal_args);
            },
            .providerDestroyed => self.provider.ptr = null,
        };
    }
};
