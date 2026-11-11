//! Original editor list rows backed by native, source-specific profile snapshots.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const profiles = @import("profile_list.zig");
const catalog = @import("catalog.zig");
const tabs = @import("source_tab.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Type = qt.qmetatype_enums.Type;
const Method = enum(i32) { registryChanged, selectedSourceTabChanged, printSettingsChanged, refreshProfiles, registryUpdated };
const Field = enum(i32) { registry, selectedSourceTab, printSettings };

pub fn register() !void {
    try profiles.register();
    try Object.register("PrintSettings.Editor", "PrintSettingsListModel");
}

pub const Model = struct {
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    source: *catalog.Catalog,
    selected: qt.QVariant,
    rows: []qt.QVariant = &.{},
    connections: [2]?qt.QMetaObject__Connection = @splat(null),
    forwarding_registry: bool = false,
    refreshing: bool = false,
    refresh_pending: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const item = switch (method) {
                .registryChanged, .selectedSourceTabChanged, .printSettingsChanged => builder.addSignal(@tagName(method) ++ "()"),
                else => builder.addSlot(@tagName(method) ++ "()"),
            };
            if (method == .refreshProfiles or method == .registryUpdated) item.setAccess(qt.qmetaobject_enums.Access.Private);
            item.delete();
        }
        inline for (.{ "PreForm::PrintSettings::PrintSettingsRegistry*", "QVariant", profiles.name }, std.enums.values(Field)) |name, field| {
            const meta = qt.QMetaType.fromName(name);
            defer meta.delete();
            const property = builder.addProperty4(@tagName(field), name, meta, @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(field != .printSettings);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        errdefer allocator.destroy(self);
        const source = try catalog.create(object);
        self.* = .{
            .object = object,
            .source = source,
            .selected = qt.QVariant.new(),
        };
        const model = self.qtModel();
        model.onRowCount(rowCount);
        model.onData(data);
        model.onRoleNames(roleNames);
        return self;
    }
    pub fn ready(self: *Model) !void {
        // Connect after qml.Object installs this type's metaobject and slots.
        self.connections = .{
            qt.QObject.connect(self.source.object, "2profilesChanged()", self.object, "1refreshProfiles()"),
            qt.QObject.connect(self.source.object, "2registryChanged()", self.object, "1registryUpdated()"),
        };
    }
    pub fn deinit(self: *Model) void {
        for (self.connections) |entry| if (entry) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        };
        self.releaseRows();
        self.selected.delete();
        self.source.object.delete();
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    fn releaseRows(self: *Model) void {
        for (self.rows) |row| row.delete();
        allocator.free(self.rows);
        self.rows = &.{};
    }
    fn emit(self: *Model, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }
    fn refresh(self: *Model) !void {
        if (self.refreshing or self.forwarding_registry) {
            self.refresh_pending = true;
            return;
        }
        self.refreshing = true;
        defer self.refreshing = false;
        while (true) {
            self.refresh_pending = false;
            const values = if (self.source.registry != null) try self.source.profiles(self.selected) else qt.QVariant.new20(&.{});
            defer values.delete();
            const rows = values.toList(allocator);
            const model = self.qtModel();
            model.beginResetModel();
            self.releaseRows();
            self.rows = rows;
            model.endResetModel();
            if (!self.refresh_pending) break;
        }
    }
    fn select(self: *Model, input: qt.QVariant) !void {
        const next = try tabs.fromVariant(input);
        const meta = next.metaType();
        defer meta.delete();
        if (self.selected.isValid() and meta.equals(self.selected.constData(), next.constData())) {
            next.delete();
            return;
        }
        self.selected.delete();
        self.selected = next;
        try self.refresh();
        self.emit(.selectedSourceTabChanged);
        self.emit(.printSettingsChanged);
    }
    fn setRegistry(self: *Model, value: ?qt.QObject) !void {
        const previous = if (self.source.registry) |old| old.ptr else null;
        if (previous == (if (value) |source| source.ptr else null)) return;
        self.forwarding_registry = true;
        defer self.forwarding_registry = false;
        try self.source.setRegistry(value);
        self.forwarding_registry = false;
        try self.refresh();
        self.emit(.registryChanged);
        self.emit(.printSettingsChanged);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (@as(Field, @enumFromInt(index))) {
            .registry => qml.arg(?*anyopaque, args, 0).* = if (self.source.registry) |value| @ptrCast(value.ptr) else null,
            .selectedSourceTab => {
                const value = if (self.selected.isValid()) qt.QVariant.new3(self.selected) else try tabs.fromVariant(self.selected);
                defer value.delete();
                qt.QMetaType.destruct(Type.QVariant, args[0].?);
                _ = qt.QMetaType.construct(Type.QVariant, args[0].?, @ptrCast(value.ptr));
            },
            .printSettings => {
                const list = try profiles.fromObjects(self.rows);
                defer list.delete();
                qt.QMetaType.destruct(list.typeId(), args[0].?);
                _ = qt.QMetaType.construct(list.typeId(), args[0].?, list.constData());
            },
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) switch (@as(Field, @enumFromInt(index))) {
            .registry => try self.setRegistry(if (qml.arg(?*anyopaque, args, 0).*) |address| .{ .ptr = @ptrCast(address) } else null),
            .selectedSourceTab => try self.select(.{ .ptr = @ptrCast(args[0].?) }),
            .printSettings => unreachable,
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (@as(Method, @enumFromInt(index))) {
            .registryChanged, .selectedSourceTabChanged, .printSettingsChanged => {},
            .refreshProfiles => {
                try self.refresh();
                if (!self.refreshing and !self.forwarding_registry) self.emit(.printSettingsChanged);
            },
            .registryUpdated => if (!self.forwarding_registry) self.emit(.registryChanged),
        };
    }
    fn state(model: qt.QAbstractListModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }
    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        return if (parent.isValid()) 0 else @intCast(state(model).rows.len);
    }
    fn data(model: qt.QAbstractListModel, index: qt.QModelIndex, _: i32) callconv(.c) qt.QVariant {
        const rows = state(model).rows;
        if (!index.isValid() or index.row() < 0 or index.row() >= rows.len or index.column() != 0 or
            @intFromPtr(index.model().ptr) != @intFromPtr(model.ptr)) return qt.QVariant.new();
        const meta = qt.QMetaType.fromName("PreForm::PrintSettings::QmlPrintSetting*");
        defer meta.delete();
        return qt.QVariant.new44(meta, rows[@intCast(index.row())].constData());
    }
    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var key: i32 = 257;
            var name: qt.C.libqt_string = .{ .len = "printSetting".len, .data = "printSetting" };
        };
        return .{ .len = 1, .keys = &Names.key, .values = &Names.name };
    }
};
