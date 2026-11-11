//! Original printer-type list roles, selection and count-based grouping.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const catalog = @import("../../printers/types.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(Model);
const names = .{ "name", "description", "machineType", "imageUrl", "learnMoreUrl", "selectedIconUrl", "normalIconUrl", "hiddenIconUrl", "isShowAll", "hasDivider", "printerTypeName", "printerCount" };
const Row = struct {
    values: [names.len]qt.QVariant,
    machines: qt.QVariant,
    order: usize = 0,
    fn deinit(self: Row) void {
        for (self.values) |value| value.delete();
        self.machines.delete();
    }
    fn get(self: Row, comptime key: []const u8) qt.QVariant {
        inline for (names, 0..) |name, index| if (comptime std.mem.eql(u8, name, key)) return self.values[index];
        @compileError("Unknown printer-type role");
    }
    fn divider(self: *Row) void {
        self.values[9].delete();
        self.values[9] = qt.QVariant.new8(true);
    }
    fn map(self: Row) !qt.QVariant {
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        inline for (names, 0..) |name, index| try fields.put(allocator, name, self.values[index]);
        return qt.QVariant.new22(allocator, fields);
    }
};

fn presentBefore(_: void, first: Row, second: Row) bool {
    return first.get("printerCount").toInt() > 0 and second.get("printerCount").toInt() == 0;
}

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "PrinterTypeListModel");
}
pub fn from(object: qt.QObject) !*Model {
    if (!object.inherits(Model.qt_class_name)) return error.ExpectedPrinterTypeListModel;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, source: qt.QObject, machines: qt.QVariant, selected: qt.QVariant) !*Model {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(source, machines);
    try self.select(selected);
    return self;
}
/// Template filters keep the catalog's fixed dental order and zero counts.
pub fn createDental(parent: ?qt.QObject) !*Model {
    const manager = try @import("../../native/context.zig").pluginManager();
    // Resolve through the native method: its argument descriptor registers the
    // enum even when no scene/workspace property has been read yet.
    const method_index = manager.metaObject().indexOfMethod("qml_getMachineTypesSupportedByWorkspace(PreForm::Core::Workspace)");
    if (method_index < 0) return error.NativeWorkspaceMethodUnavailable;
    const method = manager.metaObject().method(method_index);
    defer method.delete();
    const workspace_meta = method.parameterMetaType(0);
    defer workspace_meta.delete();
    if (workspace_meta.sizeOf2() != @sizeOf(i32)) return error.NativeWorkspaceTypeUnavailable;
    const dental: i32 = 1;
    const workspace = qt.QVariant.new44(workspace_meta, @ptrCast(&dental));
    defer workspace.delete();
    const machines = try qml.invoke(manager, "qml_getMachineTypesSupportedByWorkspace(PreForm::Core::Workspace)", &.{workspace});
    defer machines.delete();
    const input = try catalog.load(null, machines);
    defer input.delete();
    const entries = input.toList(allocator);
    defer {
        for (entries) |entry| entry.delete();
        allocator.free(entries);
    }
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    for (entries, 0..) |entry, order| {
        var row = try rowFrom(entry);
        row.order = order;
        if (row.get("isShowAll").toBool()) {
            row.deinit();
        } else {
            errdefer row.deinit();
            try self.rows.append(allocator, row);
        }
    }
    return self;
}
const Fields = struct {
    values: std.array_hash_map.String(qt.QVariant),
    fn init(value: qt.QVariant) Fields {
        return .{ .values = value.toMap(allocator) };
    }
    fn deinit(self: *Fields) void {
        for (self.values.keys()) |key| allocator.free(key);
        for (self.values.values()) |value| value.delete();
        self.values.deinit(allocator);
    }
    fn get(self: Fields, key: []const u8) !qt.QVariant {
        return self.values.get(key) orelse error.NativePrinterTypeFieldMissing;
    }
};
fn description(fields: Fields) !qt.QVariant {
    const technology = (try fields.get("technology")).toInt();
    const label = qt.QCoreApplication.translate(allocator, "PrinterTypeItem", switch (technology) {
        0 => "SLA 3D Printer",
        1 => "SLS 3D Printer",
        else => "Unknown",
    });
    defer allocator.free(label);
    const dimensions = (try fields.get("buildVolumeDimensions")).toList(allocator);
    defer allocator.free(dimensions);
    defer for (dimensions) |value| value.delete();
    if (dimensions.len != 3) return error.NativePrinterDimensionsInvalid;
    const text = try std.fmt.allocPrint(allocator, "{s}\n{d} x {d} x {d} mm", .{ label, dimensions[0].toInt(), dimensions[1].toInt(), dimensions[2].toInt() });
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}
fn rowFrom(value: qt.QVariant) !Row {
    var fields = Fields.init(value);
    defer fields.deinit();
    const printer = try fields.get("printerType");
    var values: std.ArrayList(qt.QVariant) = .empty;
    defer values.deinit(allocator);
    errdefer for (values.items) |entry| entry.delete();
    inline for (names) |name| {
        const entry = if (comptime std.mem.eql(u8, name, "name"))
            try qml.gadgetProperty(printer, "productNameString")
        else if (comptime std.mem.eql(u8, name, "description"))
            try description(fields)
        else if (comptime std.mem.eql(u8, name, "machineType"))
            try qml.gadgetProperty(printer, "machineType")
        else if (comptime std.mem.eql(u8, name, "printerTypeName"))
            try qml.gadgetProperty(printer, "name")
        else if (comptime std.mem.eql(u8, name, "isShowAll"))
            try qml.gadgetProperty(printer, "isShowAll")
        else if (comptime std.mem.eql(u8, name, "hasDivider"))
            qt.QVariant.new8(false)
        else
            qt.QVariant.new3(try fields.get(name));
        errdefer entry.delete();
        try values.append(allocator, entry);
    }
    return .{ .values = values.items[0..names.len].*, .machines = try catalog.machineList(try fields.get("supportedMachineTypes")) };
}

pub const Model = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::PrinterTypeListModel";
    pub const qt_empty_base_class_name = "PreForm::QtUtils::AssignableListModel";
    pub const qt_base: qml.QtBaseKind = .list_model;
    object: qt.QObject,
    rows: std.ArrayList(Row) = .empty,
    selected: i32 = 6,
    configuring: bool = false,
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("selectedPrinterTypeNameChanged()");
        signal.delete();
        inline for (.{ .{ "getSelectionIndex()", "int" }, .{ "getRow(int)", "QVariantMap" }, .{ "getSelectedRow()", "QVariantMap" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.setConst();
            if (comptime std.mem.eql(u8, entry[0], "getRow(int)")) method.setParameterNames(allocator, &.{"row"});
            method.delete();
        }
        inline for (.{ "selectedPrinterTypeName", "selectedRow" }, 0..) |name, index| {
            const property = builder.addProperty32(name, "QVariant", 0);
            property.setReadable(true);
            property.setWritable(index == 0);
            property.setEnumOrFlag(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{ .object = object };
        const model = self.qtModel();
        model.onRowCount(rowCount);
        model.onData(data);
        model.onRoleNames(roleNames);
        return self;
    }
    pub fn deinit(self: *Model) void {
        for (self.rows.items) |row| row.deinit();
        self.rows.deinit(allocator);
        allocator.destroy(self);
    }
    fn qtModel(self: *Model) qt.QAbstractListModel {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    /// Commit a fully built snapshot while keeping the constant QObject identity.
    pub fn replaceFrom(self: *Model, next: *Model) void {
        self.configuring = true;
        defer self.configuring = false;
        const model = self.qtModel();
        model.beginResetModel();
        for (self.rows.items) |row| row.deinit();
        self.rows.deinit(allocator);
        self.rows = next.rows;
        next.rows = .empty;
        const changed = self.selected != next.selected;
        self.selected = next.selected;
        model.endResetModel();
        if (changed) self.emit();
    }
    pub fn configure(self: *Model, source: qt.QObject, machines: qt.QVariant) !void {
        if (self.configuring) return error.PrinterTypeRefreshInProgress;
        self.configuring = true;
        defer self.configuring = false;
        const input = try catalog.load(source, machines);
        defer input.delete();
        const entries = input.toList(allocator);
        defer allocator.free(entries);
        defer for (entries) |entry| entry.delete();
        var rows: std.ArrayList(Row) = .empty;
        errdefer {
            for (rows.items) |row| row.deinit();
            rows.deinit(allocator);
        }
        var show_all: ?Row = null;
        defer if (show_all) |row| row.deinit();
        for (entries, 0..) |entry, order| {
            var row = try rowFrom(entry);
            row.order = order;
            errdefer row.deinit();
            if (row.get("isShowAll").toBool()) {
                if (show_all != null) return error.DuplicateShowAllPrinterType;
                show_all = row;
            } else try rows.append(allocator, row);
        }
        // The desktop uses a buffered stable partition: preserve the SDK's
        // order within counted and zero-printer groups. This list is small.
        std.sort.insertion(Row, rows.items, {}, presentBefore);
        var left: usize = 0;
        while (left < rows.items.len and rows.items[left].get("printerCount").toInt() > 0) left += 1;
        if (left > 0) rows.items[0].divider();
        if (left < rows.items.len) rows.items[left].divider();
        if (show_all) |row| {
            try rows.insert(allocator, 0, row);
            show_all = null;
        }
        const model = self.qtModel();
        model.beginResetModel();
        for (self.rows.items) |row| row.deinit();
        self.rows.deinit(allocator);
        self.rows = rows;
        model.endResetModel();
    }
    pub fn selectionIndex(self: *Model) i32 {
        for (self.rows.items, 0..) |row, index| if (row.get("printerTypeName").toInt() == self.selected) return @intCast(index);
        return -1;
    }
    pub fn isShowAll(self: *Model) bool {
        const index = self.selectionIndex();
        return index >= 0 and self.rows.items[@intCast(index)].get("isShowAll").toBool();
    }
    pub fn selectedMachine(self: *Model) !qt.QVariant {
        const index = self.selectionIndex();
        if (index < 0) return error.ExpectedSelectedPrinterType;
        return qt.QVariant.new3(self.rows.items[@intCast(index)].get("machineType"));
    }
    pub fn machineList(self: *Model) !qt.QVariant {
        const index = self.selectionIndex();
        if (index < 0) return error.ExpectedSelectedPrinterType;
        return qt.QVariant.new3(self.rows.items[@intCast(index)].machines);
    }
    pub fn supports(self: *Model, machine: qt.QVariant) bool {
        const index = self.selectionIndex();
        if (index < 0) return false;
        const machines = self.rows.items[@intCast(index)].machines.toList(allocator);
        defer allocator.free(machines);
        defer for (machines) |value| value.delete();
        for (machines) |value| if (catalog.sameMachine(machine, value)) return true;
        return false;
    }
    /// Show All keeps the scene when that machine is present in the queue;
    /// otherwise use the first matching family in the SDK's original order.
    pub fn queuePrinterType(self: *Model, queue: qt.QObject, current: qt.QVariant) !?qt.QVariant {
        if (!self.isShowAll() or try catalog.queueHasAnyPresent(queue, current)) return null;
        var first: ?*const Row = null;
        for (self.rows.items) |*row| {
            if (row.get("isShowAll").toBool() or (first != null and row.order >= first.?.order)) continue;
            if (try catalog.queueHasAnyPresent(queue, row.machines)) first = row;
        }
        return if (first) |row| qt.QVariant.new3(row.get("printerTypeName")) else null;
    }
    pub fn select(self: *Model, value: qt.QVariant) !void {
        // ComboBox resets can write transient indices while its rows change.
        // Keep the stable native identity until the new snapshot is complete.
        if (self.configuring) return;
        const name = value.typeName();
        if (value.typeId() != Type.Int and value.typeId() != Type.Double and value.typeId() != Type.LongLong and
            !std.mem.eql(u8, name, "PreForm::PreFormPluginManager::FormlabsPrinterType::PrinterName")) return error.InvalidPrinterTypeSelection;
        const next = value.toInt();
        if (value.typeId() == Type.Double and value.toDouble() != @as(f64, @floatFromInt(next))) return error.InvalidPrinterTypeSelection;
        if (self.selected == next) return;
        self.selected = next;
        self.emit();
    }
    fn emit(self: *Model) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    pub fn snapshot(self: *Model, index: i32) !qt.QVariant {
        if (index >= 0 and index < self.rows.items.len) return self.rows.items[@intCast(index)].map();
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        return qt.QVariant.new22(allocator, fields);
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 0) {
            try self.select(.{ .ptr = @ptrCast(args[0].?) });
        } else if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = if (index == 0) result: {
                const meta = qt.QMetaType.fromName("PreForm::PreFormPluginManager::FormlabsPrinterType::PrinterName");
                defer meta.delete();
                break :result qt.QVariant.new44(meta, @ptrCast(&self.selected));
            } else try self.snapshot(self.selectionIndex());
            defer value.delete();
            qt.QMetaType.destruct(Type.QVariant, args[0].?);
            _ = qt.QMetaType.construct(Type.QVariant, args[0].?, @ptrCast(value.ptr));
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (index == 0) self.emit() else if (index == 1) {
                if (args[0] != null) qml.arg(i32, args, 0).* = self.selectionIndex();
            } else if (index == 2 or index == 3) {
                const value = try self.snapshot(if (index == 2) qml.arg(i32, args, 1).* else self.selectionIndex());
                defer value.delete();
                if (args[0]) |destination| {
                    qt.QMetaType.destruct(Type.QVariantMap, destination);
                    _ = qt.QMetaType.construct(Type.QVariantMap, destination, value.constData());
                }
            }
        }
    }
    fn state(model: qt.QAbstractListModel) *Model {
        return Object.from(.{ .ptr = @ptrCast(model.ptr) });
    }
    fn rowCount(model: qt.QAbstractListModel, parent: qt.QModelIndex) callconv(.c) i32 {
        return if (parent.isValid()) 0 else @intCast(state(model).rows.items.len);
    }
    fn data(model: qt.QAbstractListModel, index: qt.QModelIndex, role: i32) callconv(.c) qt.QVariant {
        const self = state(model);
        if (!index.isValid() or index.row() < 0 or index.row() >= self.rows.items.len or index.column() != 0 or
            @intFromPtr(index.model().ptr) != @intFromPtr(model.ptr) or role < 257 or role >= 257 + names.len) return qt.QVariant.new();
        return qt.QVariant.new3(self.rows.items[@intCast(index.row())].values[@intCast(role - 257)]);
    }
    fn roleNames(_: qt.QAbstractListModel) callconv(.c) qt.C.libqt_map {
        const Names = struct {
            var keys = result: {
                var entries: [names.len]i32 = undefined;
                for (&entries, 0..) |*key, index| key.* = @intCast(index + 257);
                break :result entries;
            };
            var values = result: {
                var entries: [names.len]qt.C.libqt_string = undefined;
                for (names, &entries) |name, *value| value.* = .{ .len = name.len, .data = name.ptr };
                break :result entries;
            };
        };
        return .{ .len = names.len, .keys = &Names.keys, .values = &Names.values };
    }
};
