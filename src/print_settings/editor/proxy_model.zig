//! Original editor filtering and ordering on Qt's real proxy model.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
const policy = @import("profile_policy.zig");
const catalog = @import("catalog.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Type = qt.qmetatype_enums.Type;
const profile_type = "PreForm::PrintSettings::QmlPrintSetting*";
const Field = enum(i32) { pluginManager, printerTypeFilter, materialNameFilter, searchFilter, model };
const Method = enum(i32) { pluginManagerChanged, printerTypeFilterChanged, materialNameFilterChanged, searchFilterChanged, modelChanged, qml_rowOf, qml_shownCustomPrintSettingIds, pluginDestroyed };
extern fn preform_editor_profile_modified(usize, qt.QObject, qt.QVariant) callconv(.c) c_int;
extern fn preform_editor_same_identity(usize, qt.QObject, qt.QObject, *bool) callconv(.c) c_int;
extern fn preform_editor_proxy_ids(*const anyopaque, qt.QVariant) callconv(.c) c_int;

pub fn register() !void {
    if (catalog.preform_editor_uuid_list_type() <= 0) return error.EditorUuidListTypeUnavailable;
    try Object.register("PrintSettings.Editor", "PrintSettingsSortFilterProxyModel");
}

pub const Model = struct {
    pub const qt_base: qml.QtBaseKind = .sort_filter_model;
    pub const qt_class_name = "PreForm::PrintSettings::Editor::PrintSettingsSortFilterProxyModel";
    object: qt.QObject,
    plugin: ?qt.QObject = null,
    plugin_connection: ?qt.QMetaObject__Connection = null,
    filters: [3]qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const item = switch (method) {
                .qml_rowOf => builder.addMethod2("qml_rowOf(" ++ profile_type ++ ")", "int"),
                .qml_shownCustomPrintSettingIds => builder.addMethod2("qml_shownCustomPrintSettingIds()", "QList<QUuid>"),
                .pluginDestroyed => builder.addSlot("pluginDestroyed()"),
                else => builder.addSignal(@tagName(method) ++ "()"),
            };
            if (method == .qml_rowOf or method == .qml_shownCustomPrintSettingIds) item.setConst();
            if (method == .pluginDestroyed) item.setAccess(qt.qmetaobject_enums.Access.Private);
            item.delete();
        }
        inline for (std.enums.values(Field), .{ "PreForm::PreFormPluginManager::PluginManager*", "QString", "QString", "QString", "QVariant" }) |field, name| {
            const meta = qt.QMetaType.fromName(name);
            defer meta.delete();
            const property = builder.addProperty4(@tagName(field), name, meta, @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(true);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(true);
            property.setEnumOrFlag(field == .pluginManager or field == .model);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object, .filters = .{ qt.QVariant.new24(""), qt.QVariant.new24(""), qt.QVariant.new24("") } };
        const proxy = self.qtModel();
        proxy.onFilterAcceptsRow(filterAcceptsRow);
        proxy.onLessThan(lessThan);
        proxy.sort(0, qt.qnamespace_enums.SortOrder.AscendingOrder);
        return self;
    }
    pub fn ready(self: *Model) !void {
        self.qtModel().onSourceModelChanged(sourceChanged);
    }
    pub fn deinit(self: *Model) void {
        self.disconnectPlugin();
        for (self.filters) |filter| filter.delete();
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QSortFilterProxyModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    fn emit(self: *Model, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }
    fn disconnectPlugin(self: *Model) void {
        if (self.plugin_connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.plugin_connection = null;
    }
    fn setPlugin(self: *Model, value: ?qt.QObject) !void {
        if (value) |plugin| if (!plugin.inherits("PreForm::PreFormPluginManager::PluginManager")) return error.ExpectedPluginManager;
        if ((if (self.plugin) |old| old.ptr else null) == (if (value) |next| next.ptr else null)) return;
        self.disconnectPlugin();
        self.plugin = value;
        if (value) |plugin| self.plugin_connection = qt.QObject.connect(plugin, "2destroyed(QObject*)", self.object, "1pluginDestroyed()");
        self.emit(.pluginManagerChanged);
        self.qtModel().invalidateFilter();
    }
    fn setFilter(self: *Model, index: usize, value: qt.QVariant) void {
        const meta = value.metaType();
        defer meta.delete();
        if (meta.equals(self.filters[index].constData(), value.constData())) return;
        self.filters[index].delete();
        self.filters[index] = qt.QVariant.new3(value);
        self.emit(@enumFromInt(index + 1));
        self.qtModel().invalidateFilter();
    }
    fn setModel(self: *Model, value: qt.QVariant) void {
        const converted = qt.QVariant.new3(value);
        defer converted.delete();
        const meta = qt.QMetaType.new4(Type.QObjectStar);
        defer meta.delete();
        var source: qt.QAbstractItemModel = .{ .ptr = null };
        if (converted.convert(meta)) if (pointer(converted)) |object| {
            if (object.inherits("QAbstractItemModel")) source = .{ .ptr = @ptrCast(object.ptr) };
        };
        self.qtModel().setSourceModel(source);
    }
    fn modelValue(self: *Model) qt.QVariant {
        var address: ?*anyopaque = @ptrCast(self.qtModel().sourceModel().ptr);
        return qml.variant(Type.QObjectStar, @ptrCast(&address));
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = switch (@as(Field, @enumFromInt(index))) {
                .pluginManager => {
                    qml.arg(?*anyopaque, args, 0).* = if (self.plugin) |plugin| @ptrCast(plugin.ptr) else null;
                    return;
                },
                .model => self.modelValue(),
                else => qt.QVariant.new3(self.filters[@intCast(index - 1)]),
            };
            defer value.delete();
            const type_id = if (index == @intFromEnum(Field.model)) Type.QVariant else Type.QString;
            const data = if (type_id == Type.QVariant) @as(*const anyopaque, @ptrCast(value.ptr)) else value.constData();
            qt.QMetaType.destruct(type_id, args[0].?);
            _ = qt.QMetaType.construct(type_id, args[0].?, data);
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) switch (@as(Field, @enumFromInt(index))) {
            .pluginManager => try self.setPlugin(if (qml.arg(?*anyopaque, args, 0).*) |address| .{ .ptr = @ptrCast(address) } else null),
            .model => self.setModel(.{ .ptr = @ptrCast(args[0].?) }),
            else => {
                const value = qml.variant(Type.QString, args[0].?);
                defer value.delete();
                self.setFilter(@intCast(index - 1), value);
            },
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (@as(Method, @enumFromInt(index))) {
            .qml_rowOf => qml.arg(i32, args, 0).* = try self.rowOf(if (qml.arg(?*anyopaque, args, 1).*) |address| .{ .ptr = @ptrCast(address) } else null),
            .qml_shownCustomPrintSettingIds => {
                const ids = try self.shownIds();
                defer ids.delete();
                qt.QMetaType.destruct(ids.typeId(), args[0].?);
                _ = qt.QMetaType.construct(ids.typeId(), args[0].?, ids.constData());
            },
            // QPointer clears silently when its target dies in the original.
            .pluginDestroyed => self.plugin = null,
            else => {},
        };
    }
    fn rowOf(self: *Model, requested: ?qt.QObject) !i32 {
        const wanted = requested orelse return -1;
        const proxy = self.qtModel();
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        var row: i32 = 0;
        while (row < proxy.rowCount(parent)) : (row += 1) {
            const index = proxy.index(row, 0, parent);
            defer index.delete();
            const profile = profileAt(index) orelse continue;
            var same = false;
            if (preform_editor_same_identity((try native_context.library()).base, profile, wanted, &same) != 1) return error.NativeEditorIdentityComparisonFailed;
            if (same) return row;
        }
        return -1;
    }
    fn shownIds(self: *Model) !qt.QVariant {
        var ids: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (ids.items) |id| id.delete();
            ids.deinit(allocator);
        }
        const proxy = self.qtModel();
        const parent = qt.QModelIndex.new3();
        defer parent.delete();
        var row: i32 = 0;
        while (row < proxy.rowCount(parent)) : (row += 1) {
            const index = proxy.index(row, 0, parent);
            defer index.delete();
            const profile = profileAt(index) orelse continue;
            if (isCustom(profile)) try ids.append(allocator, profile.property("id"));
        }
        const values = qt.QVariant.new20(ids.items);
        defer values.delete();
        const result = qt.QVariant.new();
        errdefer result.delete();
        if (preform_editor_proxy_ids(values.constData().?, result) != 1) return error.NativeEditorUuidListConstructionFailed;
        return result;
    }
    fn accepts(self: *Model, row: i32, parent: qt.QModelIndex) !bool {
        const plugin = self.plugin orelse return false;
        const index = self.qtModel().sourceModel().index(row, 0, parent);
        defer index.delete();
        const profile = profileAt(index) orelse return false;
        const machine = try policy.machine(plugin, profile);
        defer machine.delete();
        var canonical = false;
        if (!try policy.available(plugin, profile, machine, &canonical) or (!isCustom(profile) and !canonical)) return false;
        const product = try policy.product(plugin, machine);
        defer product.delete();
        const material = profile.property("materialName");
        defer material.delete();
        if (!matchesFilter(self.filters[0], product, "All Printer Types") or !matchesFilter(self.filters[1], material, "All Materials")) return false;
        const locale = qt.QLocale.c();
        defer locale.delete();
        const search = self.filters[2].toString(allocator);
        defer allocator.free(search);
        if (search.len == 0) return true;
        const needle = locale.toLower(allocator, search);
        defer allocator.free(needle);
        if (contains(locale, product, needle)) return true;
        inline for (.{ "materialNameWithVersion", "layerThicknessAsString", "name", "description" }) |name| {
            const value = profile.property(name);
            defer value.delete();
            if (contains(locale, value, needle)) return true;
        }
        return false;
    }
    fn less(self: *Model, left: qt.QModelIndex, right: qt.QModelIndex) !bool {
        const plugin = self.plugin orelse return false;
        const a = profileAt(left) orelse return false;
        const b = profileAt(right) orelse return false;
        if (isCustom(a) and isCustom(b)) {
            const first = qt.QVariant.new();
            defer first.delete();
            const second = qt.QVariant.new();
            defer second.delete();
            const base = (try native_context.library()).base;
            if (preform_editor_profile_modified(base, a, first) != 1 or preform_editor_profile_modified(base, b, second) != 1) return error.NativeEditorModifiedTimeUnavailable;
            // Upstream uses >= for dates and falls through on an undated left
            // operand. Keep newest first with a strict, symmetric ordering.
            if (first.isValid() != second.isValid()) return first.isValid();
            if (first.isValid()) {
                const first_date = first.toDateTime();
                defer first_date.delete();
                const second_date = second.toDateTime();
                defer second_date.delete();
                if (first_date.isValid() != second_date.isValid()) return first_date.isValid();
                return first_date.toMSecsSinceEpoch() > second_date.toMSecsSinceEpoch();
            }
        }
        const open_a = a.property("isOpenMaterial");
        defer open_a.delete();
        const open_b = b.property("isOpenMaterial");
        defer open_b.delete();
        if (open_a.toBool() != open_b.toBool()) return open_a.toBool();
        const machine_a = try policy.machine(plugin, a);
        defer machine_a.delete();
        const machine_b = try policy.machine(plugin, b);
        defer machine_b.delete();
        const product_a = try policy.product(plugin, machine_a);
        defer product_a.delete();
        const product_b = try policy.product(plugin, machine_b);
        defer product_b.delete();
        const product_order = compare(product_a, product_b);
        if (product_order != 0) return product_order < 0;
        inline for (.{ "materialNameWithVersion", "layerThicknessAsString", "name" }) |name| {
            const first = a.property(name);
            defer first.delete();
            const second = b.property(name);
            defer second.delete();
            const order = compare(first, second);
            if (order != 0) return order < 0;
        }
        return false;
    }
    fn filterAcceptsRow(proxy: qt.QSortFilterProxyModel, row: i32, parent: qt.QModelIndex) callconv(.c) bool {
        return state(proxy).accepts(row, parent) catch |err| fail(err);
    }
    fn lessThan(proxy: qt.QSortFilterProxyModel, left: qt.QModelIndex, right: qt.QModelIndex) callconv(.c) bool {
        return state(proxy).less(left, right) catch |err| fail(err);
    }
    fn sourceChanged(proxy: qt.QSortFilterProxyModel) callconv(.c) void {
        state(proxy).emit(.modelChanged);
    }
};

fn state(proxy: qt.QSortFilterProxyModel) *Model {
    return Object.from(.{ .ptr = @ptrCast(proxy.ptr) });
}
fn pointer(value: qt.QVariant) ?qt.QObject {
    const data = value.constData() orelse return null;
    const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(data))).* orelse return null;
    return .{ .ptr = @ptrCast(address) };
}
fn profileAt(index: qt.QModelIndex) ?qt.QObject {
    if (!index.isValid()) return null;
    const value = index.data1(257);
    defer value.delete();
    const meta = value.metaType();
    defer meta.delete();
    if (meta.flags() & qt.qmetatype_enums.TypeFlag.PointerToQObject == 0) return null;
    const profile = pointer(value) orelse return null;
    return if (profile.inherits("PreForm::PrintSettings::QmlPrintSetting")) profile else null;
}
fn isCustom(profile: qt.QObject) bool {
    const source = profile.property("source");
    defer source.delete();
    return source.toInt() == 1;
}
fn compare(first: qt.QVariant, second: qt.QVariant) i32 {
    const a = first.toString(allocator);
    defer allocator.free(a);
    const b = second.toString(allocator);
    defer allocator.free(b);
    return qt.QString.compare5(a, b);
}
fn matchesFilter(filter: qt.QVariant, value: qt.QVariant, all: [:0]const u8) bool {
    const translated = qt.QCoreApplication.translate(allocator, "QObject", all);
    defer allocator.free(translated);
    const text = filter.toString(allocator);
    defer allocator.free(text);
    return std.mem.eql(u8, text, translated) or compare(filter, value) == 0;
}
fn contains(locale: qt.QLocale, value: qt.QVariant, needle: []const u8) bool {
    const text = value.toString(allocator);
    defer allocator.free(text);
    const lower = locale.toLower(allocator, text);
    defer allocator.free(lower);
    return std.mem.indexOf(u8, lower, needle) != null;
}
fn fail(err: anyerror) noreturn {
    var buffer: [256]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"editor_proxy_failed\",\"code\":\"{s}\"}}\n", .{@errorName(err)}) catch unreachable;
    _ = std.c.write(2, message.ptr, message.len);
    std.process.exit(1);
}
