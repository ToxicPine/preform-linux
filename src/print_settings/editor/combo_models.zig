//! Original editor filter choices, native snapshots, and current-tab counts.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const native_context = @import("../../native/context.zig");
const profiles = @import("../resolver.zig");
const sequence = @import("profile_list.zig");
const policy = @import("profile_policy.zig");
const catalog = @import("catalog.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Type = qt.qmetatype_enums.Type;
const Field = enum(i32) { printSettings, pluginManager, registry, printerTypeSelectionIndex, showItemCounts, printSettingsMaterialNamesSet, printSettingsPrinterTypeSet };
const Method = enum(i32) { pluginManagerChanged, registryChanged, printSettingsChanged, printerTypeSelectionIndexChanged, printerTypeSetChanged, materialNamesSetChanged, showItemCountsChanged, indexOfPrinterType, indexOfMaterial, pluginDestroyed };

pub fn register() !void {
    try sequence.register();
    try Object.register("PrintSettings.Editor", "PrintSettingsComboBoxModels");
}

const Row = struct {
    text: []const u8,
    icon: []const u8,
    count: i32 = -1,
    divider: bool = false,

    fn create(text: []const u8, icon: []const u8) !Row {
        const label = try allocator.dupe(u8, text);
        errdefer allocator.free(label);
        return .{ .text = label, .icon = try allocator.dupe(u8, icon) };
    }
    fn deinit(self: Row) void {
        allocator.free(self.text);
        allocator.free(self.icon);
    }
    fn variant(self: Row) !qt.QVariant {
        const count = if (self.count < 0) "" else try std.fmt.allocPrint(allocator, "{d}", .{self.count});
        defer if (self.count >= 0) allocator.free(count);
        const values = [_]qt.QVariant{ qt.QVariant.new24(self.text), qt.QVariant.new24(self.icon), qt.QVariant.new8(true), qt.QVariant.new24(count), qt.QVariant.new8(self.count == 0), qt.QVariant.new8(self.divider) };
        defer for (values) |value| value.delete();
        var map: std.array_hash_map.String(qt.QVariant) = .empty;
        defer map.deinit(allocator);
        inline for (.{ "text", "icon", "enabled", "secondaryText", "dimmed", "hasDivider" }, values) |key, value| try map.put(allocator, key, value);
        return qt.QVariant.new22(allocator, map);
    }
    fn less(_: void, a: Row, b: Row) bool {
        return qt.QString.compare5(a.text, b.text) < 0;
    }
};
const Available = struct {
    printer: []const u8,
    printer_icon: []const u8,
    material: []const u8,
    material_icon: []const u8,
    code: []const u8,
    fn deinit(self: Available) void {
        inline for (.{ "printer", "printer_icon", "material", "material_icon", "code" }) |field| allocator.free(@field(self, field));
    }
};
const CountName = struct {
    printer: []const u8,
    material: []const u8,
    fn deinit(self: CountName) void {
        allocator.free(self.printer);
        allocator.free(self.material);
    }
};
const Machines = struct {
    plugin: qt.QObject,
    values: std.ArrayList(Entry) = .empty,
    const Entry = struct { value: qt.QVariant, name: []const u8, icon: []const u8, available: bool };
    fn deinit(self: *Machines) void {
        for (self.values.items) |entry| {
            entry.value.delete();
            allocator.free(entry.name);
            allocator.free(entry.icon);
        }
        self.values.deinit(allocator);
    }
    fn get(self: *Machines, profile: qt.QObject) !Entry {
        const value = try policy.machine(self.plugin, profile);
        var retained = false;
        defer if (!retained) value.delete();
        const meta = value.metaType();
        defer meta.delete();
        for (self.values.items) |entry| if (meta.equals(value.constData(), entry.value.constData())) return entry;
        const label = try policy.product(self.plugin, value);
        defer label.delete();
        const name = label.toString(allocator);
        errdefer allocator.free(name);
        const icon_value = try qml.invoke(self.plugin, "qml_getProductIconPath(PreForm::MachineTypeModel)", &.{value});
        defer icon_value.delete();
        const icon = icon_value.toString(allocator);
        errdefer allocator.free(icon);
        var canonical = false;
        const entry = Entry{ .value = value, .name = name, .icon = icon, .available = try policy.available(self.plugin, profile, value, &canonical) };
        try self.values.append(allocator, entry);
        retained = true;
        return entry;
    }
};

pub const Model = struct {
    pub const qt_class_name = "PreForm::PrintSettings::Editor::PrintSettingsComboBoxModels";
    object: qt.QObject,
    source: *catalog.Catalog,
    plugin: ?qt.QObject = null,
    plugin_connection: ?qt.QMetaObject__Connection = null,
    snapshots: []qt.QObject = &.{},
    available: []Available = &.{},
    counts: []CountName = &.{},
    printers: []Row = &.{},
    materials: []Row = &.{},
    printer_index: i32 = -1,
    show_counts: bool = false,
    rebuilding: bool = false,
    rebuild_pending: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const item = switch (method) {
                .indexOfPrinterType, .indexOfMaterial => builder.addMethod2(@tagName(method) ++ "(QString)", "int"),
                .pluginDestroyed => builder.addSlot("pluginDestroyed()"),
                else => builder.addSignal(@tagName(method) ++ "()"),
            };
            if (method == .indexOfPrinterType or method == .indexOfMaterial) {
                item.setConst();
                item.setParameterNames(allocator, &.{if (method == .indexOfPrinterType) "printerTypeText" else "materialText"});
            }
            if (method == .pluginDestroyed) item.setAccess(qt.qmetaobject_enums.Access.Private);
            item.delete();
        }
        inline for (std.enums.values(Field), .{ sequence.name, "PreForm::PreFormPluginManager::PluginManager*", "PreForm::PrintSettings::PrintSettingsRegistry*", "int", "bool", "QVariantList", "QVariantList" }, .{ Method.printSettingsChanged, Method.pluginManagerChanged, Method.registryChanged, Method.printerTypeSelectionIndexChanged, Method.showItemCountsChanged, Method.materialNamesSetChanged, Method.printerTypeSetChanged }) |field, name, notify| {
            const meta = qt.QMetaType.fromName(name);
            defer meta.delete();
            const property = builder.addProperty4(@tagName(field), name, meta, @intFromEnum(notify));
            property.setReadable(true);
            property.setWritable(@intFromEnum(field) < 5);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(@intFromEnum(field) < 5);
            property.setEnumOrFlag(field != .printerTypeSelectionIndex and field != .showItemCounts);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .source = try catalog.create(object) };
        return self;
    }
    pub fn deinit(self: *Model) void {
        self.disconnectPlugin();
        release(qt.QObject, self.snapshots);
        release(Available, self.available);
        release(CountName, self.counts);
        release(Row, self.printers);
        release(Row, self.materials);
        self.source.object.delete();
        allocator.destroy(self);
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
        if ((if (self.plugin) |old| old.ptr else null) == (if (value) |next| next.ptr else null)) return;
        self.disconnectPlugin();
        self.plugin = value;
        if (value) |plugin| self.plugin_connection = qt.QObject.connect(plugin, "2destroyed(QObject*)", self.object, "1pluginDestroyed()");
        self.emit(.pluginManagerChanged);
        try self.rebuild();
    }
    fn setRegistry(self: *Model, value: ?qt.QObject) !void {
        if ((if (self.source.registry) |old| old.ptr else null) == (if (value) |next| next.ptr else null)) return;
        try self.source.setRegistry(value);
        self.emit(.registryChanged);
        try self.rebuild();
    }
    fn setInput(self: *Model, input: qt.QVariant) !void {
        const rows = input.toList(allocator);
        defer allocator.free(rows);
        defer for (rows) |row| row.delete();
        var copies: std.ArrayList(qt.QObject) = .empty;
        errdefer for (copies.items) |copy| copy.delete();
        defer copies.deinit(allocator);
        for (rows) |row| {
            const profile = try profileObject(row) orelse continue;
            const copy = try snapshot(profile);
            errdefer copy.delete();
            try copies.append(allocator, copy);
        }
        const next = try copies.toOwnedSlice(allocator);
        release(qt.QObject, self.snapshots);
        self.snapshots = next;
        for (next) |copy| copy.setParent(self.object);
        try self.rebuild();
        self.emit(.printSettingsChanged);
    }
    fn inputValue(self: *Model) !qt.QVariant {
        var copies: std.ArrayList(qt.QObject) = .empty;
        defer copies.deinit(allocator);
        var published = false;
        defer if (!published) for (copies.items) |copy| copy.delete();
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        defer for (values.items) |value| value.delete();
        for (self.snapshots) |profile| {
            const copy = try snapshot(profile);
            copies.append(allocator, copy) catch |err| {
                copy.delete();
                return err;
            };
            qt.QQmlEngine.setObjectOwnership(copy, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            var address: ?*anyopaque = @ptrCast(copy.ptr);
            const value = qml.variant(Type.QObjectStar, @ptrCast(&address));
            errdefer value.delete();
            try values.append(allocator, value);
        }
        const result = try sequence.fromObjects(values.items);
        published = true;
        return result;
    }
    fn rebuild(self: *Model) !void {
        if (self.plugin == null) return;
        if (self.rebuilding) {
            self.rebuild_pending = true;
            return;
        }
        self.rebuilding = true;
        defer self.rebuilding = false;
        while (true) {
            self.rebuild_pending = false;
            try self.rebuildOnce();
            if (!self.rebuild_pending) break;
        }
    }
    fn rebuildOnce(self: *Model) !void {
        var machines = Machines{ .plugin = self.plugin orelse return };
        defer machines.deinit();
        var choices: std.ArrayList(Available) = .empty;
        defer choices.deinit(allocator);
        errdefer for (choices.items) |entry| entry.deinit();
        var counts: std.ArrayList(CountName) = .empty;
        defer counts.deinit(allocator);
        errdefer for (counts.items) |entry| entry.deinit();
        const universe = if (self.source.registry != null) all: {
            const unselected = qt.QVariant.new();
            defer unselected.delete();
            break :all try self.source.profiles(unselected);
        } else null;
        defer if (universe) |value| value.delete();
        const rows = if (universe) |value| value.toList(allocator) else null;
        defer if (rows) |values| {
            for (values) |value| value.delete();
            allocator.free(values);
        };
        if (rows) |values| {
            for (values) |value| try appendAvailable(&choices, &machines, try profileObject(value) orelse continue);
        } else for (self.snapshots) |profile| try appendAvailable(&choices, &machines, profile);
        for (self.snapshots) |profile| {
            const machine = try machines.get(profile);
            const printer = try allocator.dupe(u8, machine.name);
            errdefer allocator.free(printer);
            const material = try propertyText(profile, "materialName");
            errdefer allocator.free(material);
            try counts.append(allocator, .{ .printer = printer, .material = material });
        }
        const next_choices = try choices.toOwnedSlice(allocator);
        const next_counts = counts.toOwnedSlice(allocator) catch |err| {
            release(Available, next_choices);
            return err;
        };
        release(Available, self.available);
        release(CountName, self.counts);
        self.available = next_choices;
        self.counts = next_counts;
        var printers: std.ArrayList(Row) = .empty;
        defer printers.deinit(allocator);
        errdefer for (printers.items) |row| row.deinit();
        for (self.available) |entry| try appendUnique(&printers, entry.printer, entry.printer_icon);
        std.mem.sort(Row, printers.items, {}, Row.less);
        if (self.show_counts) self.countRows(printers.items, 0, false, null);
        const next = try printers.toOwnedSlice(allocator);
        release(Row, self.printers);
        self.printers = next;
        self.emit(.printerTypeSetChanged);
        try self.rebuildMaterials();
    }
    fn rebuildMaterials(self: *Model) !void {
        if (self.plugin == null) return;
        const printer = if (self.printer_index >= 0 and self.printer_index < self.printers.len) self.printers[@intCast(self.printer_index)].text else null;
        var rows: std.ArrayList(Row) = .empty;
        defer rows.deinit(allocator);
        errdefer for (rows.items) |row| row.deinit();
        for (self.available) |entry| {
            if (printer) |selected| if (!std.mem.eql(u8, selected, entry.printer)) continue;
            try appendUnique(&rows, entry.material, entry.material_icon);
        }
        std.mem.sort(Row, rows.items, {}, Row.less);
        const code = try policy.openMaterialCode();
        defer code.delete();
        const open = code.toString(allocator);
        defer allocator.free(open);
        // Remove the generic open-material row, preserving user-created
        // profiles and their counts. The original removes the first matching name.
        for (self.available) |entry| {
            if (printer) |selected| if (!std.mem.eql(u8, selected, entry.printer)) continue;
            if (!std.mem.eql(u8, entry.code, open)) continue;
            if (entry.material.len != 0) for (rows.items, 0..) |row, index| {
                if (std.mem.eql(u8, row.text, entry.material)) {
                    rows.orderedRemove(index).deinit();
                    break;
                }
            };
            break;
        }
        const all_label = qt.QCoreApplication.translate(allocator, "QObject", "All Materials");
        defer allocator.free(all_label);
        const all = try Row.create(all_label, "qrc:/icons/print-settings-editor/resin-droplet");
        rows.insert(allocator, 0, all) catch |err| {
            all.deinit();
            return err;
        };
        if (self.show_counts) {
            self.countRows(rows.items, 1, true, printer);
            var count: i32 = 0;
            for (self.counts) |entry| {
                if (printer) |selected| if (!std.mem.eql(u8, selected, entry.printer)) continue;
                count += 1;
            }
            rows.items[0].count = count;
        }
        const next = try rows.toOwnedSlice(allocator);
        release(Row, self.materials);
        self.materials = next;
        self.emit(.materialNamesSetChanged);
    }
    fn countRows(self: *Model, rows: []Row, skip: usize, material: bool, printer: ?[]const u8) void {
        for (rows[skip..]) |*row| {
            row.count = 0;
            row.divider = false;
            for (self.counts) |entry| {
                if (printer) |selected| if (!std.mem.eql(u8, selected, entry.printer)) continue;
                if (std.mem.eql(u8, row.text, if (material) entry.material else entry.printer)) row.count += 1;
            }
        }
        // std.mem.sort is stable: alphabetical order survives both partitions.
        const Counts = struct {
            fn less(_: void, a: Row, b: Row) bool {
                return a.count != 0 and b.count == 0;
            }
        };
        std.mem.sort(Row, rows[skip..], {}, Counts.less);
        for (rows[skip..], skip..) |*row, index| if (row.count == 0) {
            row.divider = index != skip;
            break;
        };
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const field: Field = @enumFromInt(index);
            switch (field) {
                .pluginManager, .registry => {
                    const value = if (field == .pluginManager) self.plugin else self.source.registry;
                    qml.arg(?*anyopaque, args, 0).* = if (value) |pointer| @ptrCast(pointer.ptr) else null;
                    return;
                },
                .printerTypeSelectionIndex => {
                    qml.arg(i32, args, 0).* = self.printer_index;
                    return;
                },
                .showItemCounts => {
                    qml.arg(bool, args, 0).* = self.show_counts;
                    return;
                },
                else => {},
            }
            const value = if (field == .printSettings) try self.inputValue() else try rowList(if (field == .printSettingsMaterialNamesSet) self.materials else self.printers);
            defer value.delete();
            const type_id = if (field == .printSettings) value.typeId() else Type.QVariantList;
            qt.QMetaType.destruct(type_id, args[0].?);
            _ = qt.QMetaType.construct(type_id, args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) switch (@as(Field, @enumFromInt(index))) {
            .printSettings => {
                const meta = qt.QMetaType.fromName(sequence.name);
                defer meta.delete();
                const value = qt.QVariant.new44(meta, args[0].?);
                defer value.delete();
                try self.setInput(value);
            },
            .pluginManager, .registry => |field| {
                const value: ?qt.QObject = if (qml.arg(?*anyopaque, args, 0).*) |pointer| .{ .ptr = @ptrCast(pointer) } else null;
                if (field == .pluginManager) try self.setPlugin(value) else try self.setRegistry(value);
            },
            .printerTypeSelectionIndex => {
                const value = qml.arg(i32, args, 0).*;
                if (self.printer_index == value) return;
                self.printer_index = value;
                try self.rebuildMaterials();
                self.emit(.printerTypeSelectionIndexChanged);
            },
            .showItemCounts => {
                const value = qml.arg(bool, args, 0).*;
                if (self.show_counts == value) return;
                self.show_counts = value;
                self.emit(.showItemCountsChanged);
                try self.rebuild();
            },
            else => {},
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (@as(Method, @enumFromInt(index))) {
            .indexOfPrinterType, .indexOfMaterial => |method| {
                if (args[0] == null) return;
                const text = qml.variant(Type.QString, args[1].?);
                defer text.delete();
                const label = text.toString(allocator);
                defer allocator.free(label);
                const rows = if (method == .indexOfPrinterType) self.printers else self.materials;
                qml.arg(i32, args, 0).* = 0;
                for (rows, 0..) |row, row_index| if (std.mem.eql(u8, row.text, label)) {
                    qml.arg(i32, args, 0).* = @intCast(row_index);
                    break;
                };
            },
            .pluginDestroyed => self.plugin = null,
            else => {},
        };
    }
};

fn appendAvailable(rows: *std.ArrayList(Available), machines: *Machines, profile: qt.QObject) !void {
    const machine = try machines.get(profile);
    if (!machine.available) return;
    const printer = try allocator.dupe(u8, machine.name);
    errdefer allocator.free(printer);
    const printer_icon = try allocator.dupe(u8, machine.icon);
    errdefer allocator.free(printer_icon);
    const material = try propertyText(profile, "materialName");
    errdefer allocator.free(material);
    const code_value = profile.property("materialCode");
    defer code_value.delete();
    const code = code_value.toString(allocator);
    errdefer allocator.free(code);
    const known = try qml.invoke(try native_context.consumables(), "isMaterialCodeRecognized(QString)", &.{code_value});
    defer known.delete();
    const icon = if (known.toBool()) try std.fmt.allocPrint(allocator, "qrc:/lib/UI/icons/resin_droplets/{s}.svg", .{code[0..@min(code.len, 6)]}) else try allocator.dupe(u8, "qrc:/lib/UI/icons/resin_droplets/Unknown.svg");
    errdefer allocator.free(icon);
    try rows.append(allocator, .{ .printer = printer, .printer_icon = printer_icon, .material = material, .material_icon = icon, .code = code });
}
fn appendUnique(rows: *std.ArrayList(Row), text: []const u8, icon: []const u8) !void {
    for (rows.items) |row| if (std.mem.eql(u8, row.text, text)) return;
    const row = try Row.create(text, icon);
    errdefer row.deinit();
    try rows.append(allocator, row);
}
fn rowList(rows: []const Row) !qt.QVariant {
    const values = try allocator.alloc(qt.QVariant, rows.len);
    defer allocator.free(values);
    var used: usize = 0;
    defer for (values[0..used]) |value| value.delete();
    for (rows, 0..) |row, index| {
        values[index] = try row.variant();
        used += 1;
    }
    return qt.QVariant.new20(values);
}
fn snapshot(profile: qt.QObject) !qt.QObject {
    const message = qt.QVariant.new24("");
    defer message.delete();
    const address = try profiles.cloneProfile(@ptrCast(profile.ptr), message) orelse return error.NativeEditorSnapshotFailed;
    return .{ .ptr = @ptrCast(address) };
}
fn propertyText(profile: qt.QObject, name: [:0]const u8) ![]const u8 {
    const value = profile.property(name);
    defer value.delete();
    if (value.typeId() != Type.QString) return error.NativeEditorPresentationTypeMismatch;
    return value.toString(allocator);
}
fn profileObject(value: qt.QVariant) !?qt.QObject {
    const meta = value.metaType();
    defer meta.delete();
    if (meta.flags() & qt.qmetatype_enums.TypeFlag.PointerToQObject == 0) return error.ExpectedNativePrintSetting;
    const data = value.constData() orelse return error.ExpectedNativePrintSetting;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(data))).* orelse return null;
    const result = qt.QObject{ .ptr = @ptrCast(pointer) };
    if (!result.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    return result;
}
fn release(comptime T: type, values: []T) void {
    for (values) |value| if (T == qt.QObject) value.delete() else value.deinit();
    allocator.free(values);
}
