//! Preset-picker selections and queued model paths; scene application is separate.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const presets = @import("preset.zig");
const registry = @import("registry.zig");
const native_context = @import("../native/context.zig");
const catalog = @import("../printers/types.zig");
const profiles = @import("../print_settings/resolver.zig");
const models = @import("model_data.zig");
const allocator = std.heap.c_allocator;
const Call = qt.qobjectdefs_enums.Call;
const Object = qml.Object(Controller);
const Signal = enum(i32) { presetsRegistryChanged, presetsChanged, presetSelectionChanged, printerChanged, modelDataChanged };
const Method = enum(i32) {
    qml_addModelPaths = std.enums.values(Signal).len,
    qml_deleteModel,
    qml_deletePreset,
    qml_tryPreselectingPreset,
    qml_selectWorkingPreset,
    registryDestroyed,
    selectionDestroyed,
    printerDestroyed,
    onRegistryChanged,
};
const Field = enum(i32) { presetsRegistry, presets, templates, selectedPreset, presetCompatiblePrinterTypes, printer, modelData };
const fields = .{
    .{ registry.Registry.qt_class_name ++ "*", Signal.presetsRegistryChanged },
    .{ presets.List.name, Signal.presetsChanged },
    .{ presets.List.name, Signal.presetsChanged },
    .{ presets.pointer_name, Signal.presetSelectionChanged },
    .{ "QList<PreForm::MachineTypeModel>", Signal.presetSelectionChanged },
    .{ "QObject*", Signal.printerChanged },
    .{ models.list_name, Signal.modelDataChanged },
};

pub fn register() !void {
    try models.register();
    const scene = qt.QMetaType.fromName("PreForm::Core::QmlScene*");
    defer scene.delete();
    if (!scene.isValid()) return error.NativeSceneTypeUnavailable;
    // Preserve the original method's local spelling while retaining the SDK's
    // real pointer metatype and its QML conversion rules.
    qt.QMetaType.registerNormalizedTypedef("QmlScene*", scene);
    try Object.register("UI", "ApplyPresetController");
}

const Controller = struct {
    pub const qt_class_name = "PreForm::UI::ApplyPresetController";
    object: qt.QObject,
    source: ?qt.QObject = null,
    selected: ?qt.QObject = null,
    printer: ?qt.QObject = null,
    source_connection: ?qt.QMetaObject__Connection = null,
    selection_connection: ?qt.QMetaObject__Connection = null,
    printer_connection: ?qt.QMetaObject__Connection = null,
    paths: std.ArrayList(qt.QUrl) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ switch (method) {
                .qml_addModelPaths => "(QList<QUrl>)",
                .qml_deleteModel => "(" ++ models.name ++ ")",
                .qml_deletePreset => "(" ++ presets.pointer_name ++ ")",
                .qml_tryPreselectingPreset => "(QmlScene*)",
                else => "()",
            };
            const descriptor = if (@intFromEnum(method) < @intFromEnum(Method.registryDestroyed)) builder.addMethod2(signature, "void") else builder.addSlot(signature);
            if (@intFromEnum(method) >= @intFromEnum(Method.registryDestroyed)) descriptor.setAccess(qt.qmetaobject_enums.Access.Private);
            switch (method) {
                .qml_addModelPaths => descriptor.setParameterNames(allocator, &.{"paths"}),
                .qml_deleteModel => descriptor.setParameterNames(allocator, &.{"modelData"}),
                .qml_deletePreset => descriptor.setParameterNames(allocator, &.{"preset"}),
                .qml_tryPreselectingPreset => descriptor.setParameterNames(allocator, &.{"scene"}),
                else => {},
            }
            descriptor.delete();
        }
        inline for (std.enums.values(Field), fields) |field, spec| {
            const property = builder.addProperty32(@tagName(field), spec[0], @intFromEnum(spec[1]));
            property.setReadable(true);
            property.setWritable(field == .presetsRegistry or field == .selectedPreset or field == .printer);
            property.setStdCppSet(field == .selectedPreset or field == .printer);
            property.setEnumOrFlag(field != .printer);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object };
        return self;
    }
    pub fn ready(self: *Controller) !void {
        const connection = qt.QObject.connect(self.object, "2presetsRegistryChanged()", self.object, "1onRegistryChanged()");
        connection.delete();
    }
    pub fn deinit(self: *Controller) void {
        disconnect(&self.source_connection);
        disconnect(&self.selection_connection);
        disconnect(&self.printer_connection);
        for (self.paths.items) |path| path.delete();
        self.paths.deinit(allocator);
        allocator.destroy(self);
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn setRegistry(self: *Controller, next: ?qt.QObject) !void {
        if (next) |value| if (!value.inherits(registry.Registry.qt_class_name)) return error.ExpectedPresetRegistry;
        if (same(self.source, next)) return;
        disconnect(&self.source_connection);
        self.source = next;
        if (next) |value| self.source_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.object, "1registryDestroyed()");
        self.emit(.presetsRegistryChanged);
    }
    fn select(self: *Controller, next: ?qt.QObject) !void {
        if (next) |value| _ = try presets.state(value);
        if (same(self.selected, next)) return;
        disconnect(&self.selection_connection);
        self.selected = next;
        if (next) |value| self.selection_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.object, "1selectionDestroyed()");
        self.emit(.presetSelectionChanged);
    }
    fn setPrinter(self: *Controller, next: ?qt.QObject) !void {
        // The original setter accepts only the native I_Printer implementation.
        const accepted = if (next) |value| if (value.inherits("PreForm::Printer::I_Printer")) next else null else null;
        if (same(self.printer, accepted)) return;
        disconnect(&self.printer_connection);
        self.printer = accepted;
        if (accepted) |value| self.printer_connection = qt.QObject.connect(value, "2destroyed(QObject*)", self.object, "1printerDestroyed()");
        self.emit(.printerChanged);
    }
    fn selectWorking(self: *Controller) !void {
        const source = self.source orelse return;
        self.emit(.presetsChanged);
        const id = try qml.invoke(source, "qml_getWorkingPresetId()", &.{});
        defer id.delete();
        const text = id.toString(allocator);
        defer allocator.free(text);
        const uuid = qt.QUuid.new6(text);
        defer uuid.delete();
        const identity = qt.QVariant.new29(uuid);
        defer identity.delete();
        const found = try qml.invoke(source, "findCustomPreset(QUuid)", &.{identity});
        defer found.delete();
        if (objectValue(found)) |value| try self.select(value);
    }
    fn presetList(self: *Controller, templates: bool) !qt.QVariant {
        const source = self.source orelse return presets.List.fromObjects(&.{});
        if (!templates) return qml.invoke(source, "getCustomPresets()", &.{});
        const snapshots = try registry.SnapshotList.init(source, .default);
        defer snapshots.deinit();
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        defer for (values.items) |value| value.delete();
        errdefer for (values.items) |value| if (objectValue(value)) |snapshot| snapshot.delete();
        for (snapshots.values, 0..) |_, index| {
            const candidate = snapshots.at(index);
            const id = (try presets.state(candidate)).properties[5].toString(allocator);
            defer allocator.free(id);
            // The picker hints are the original Form 3B templates. The editor
            // independently offers every supported dental printer family.
            if (!std.mem.eql(u8, id, "FRMB-3-0")) continue;
            const snapshot = try presets.copy(null, candidate);
            qt.QJSEngine.setObjectOwnership(snapshot, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            const value = pointer(presets.pointer_name, snapshot);
            errdefer value.delete();
            errdefer snapshot.delete();
            try values.append(allocator, value);
        }
        return presets.List.fromObjects(values.items);
    }
    fn compatible(self: *Controller) !qt.QVariant {
        const selected = self.selected orelse return emptyMachines();
        const id = (try presets.state(selected)).properties[5];
        const manager = try native_context.pluginManager();
        const available = manager.property("machineTypes");
        defer available.delete();
        const rows = try catalog.load(null, available);
        defer rows.delete();
        const values = rows.toList(allocator);
        defer allocator.free(values);
        defer for (values) |value| value.delete();
        for (values) |row| {
            const printer_type = mapField(row, "printerType");
            defer printer_type.delete();
            const show_all = try qml.gadgetProperty(printer_type, "isShowAll");
            defer show_all.delete();
            if (show_all.toBool()) continue;
            const machines = mapField(row, "supportedMachineTypes");
            defer machines.delete();
            const entries = machines.toList(allocator);
            defer allocator.free(entries);
            defer for (entries) |value| value.delete();
            for (entries) |machine| {
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const metadata = try profiles.machineIdentifier(machine, diagnostic);
                defer metadata.delete();
                const machine_id = mapField(metadata, "machine_type_id");
                defer machine_id.delete();
                if (equal(id, machine_id)) return catalog.machineList(machines);
            }
        }
        return emptyMachines();
    }
    fn preselect(self: *Controller, scene: ?qt.QObject) !void {
        if (self.selected != null or scene == null or self.source == null) return;
        const material_knobs = scene.?.property("material_SceneKnobs");
        defer material_knobs.delete();
        const knobs = objectValue(material_knobs) orelse return error.NativeSceneMaterialUnavailable;
        const allowed = knobs.property("identifier_allowedMachineTypeIds");
        defer allowed.delete();
        const ids = allowed.toList(allocator);
        defer allocator.free(ids);
        defer for (ids) |id| id.delete();
        const material = knobs.property("identifier_materialCode");
        defer material.delete();
        const snapshots = try registry.SnapshotList.init(self.source.?, .custom);
        defer snapshots.deinit();
        for (snapshots.values, 0..) |_, index| {
            const candidate = snapshots.at(index);
            const preset = try presets.state(candidate);
            var matches = false;
            for (ids) |id| if (equal(id, preset.properties[5])) {
                matches = true;
                break;
            };
            if (!matches) continue;
            const code = preset.profile.?.property("materialCode");
            defer code.delete();
            if (!equal(material, code)) continue;
            const snapshot = try presets.copy(null, candidate);
            errdefer snapshot.delete();
            qt.QJSEngine.setObjectOwnership(snapshot, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
            try self.select(snapshot);
            return;
        }
    }
    fn addPaths(self: *Controller, input: qt.QVariant) !void {
        const values = input.toList(allocator);
        defer allocator.free(values);
        defer for (values) |value| value.delete();
        const api = try native_context.library();
        try self.paths.ensureUnusedCapacity(allocator, values.len);
        for (values) |value| {
            const url = value.toUrl();
            defer url.delete();
            const caption = url.fileName(allocator);
            defer allocator.free(caption);
            if (!api.function(.supported_model_file)(@ptrCast(url.ptr)) and !std.ascii.endsWithIgnoreCase(caption, ".form")) continue;
            self.paths.appendAssumeCapacity(qt.QUrl.new2(url));
        }
        self.emit(.modelDataChanged);
    }
    fn deleteModel(self: *Controller, value: qt.QVariant) !void {
        const loaded = try models.read(value, "isLoaded");
        defer loaded.delete();
        if (loaded.toBool()) return;
        const path = try models.read(value, "path");
        defer path.delete();
        for (self.paths.items, 0..) |candidate, index| {
            const candidate_value = qt.QVariant.new26(candidate);
            defer candidate_value.delete();
            if (equal(candidate_value, path)) {
                const removed = self.paths.orderedRemove(index);
                removed.delete();
                break;
            }
        }
        self.emit(.modelDataChanged);
    }
    fn modelData(self: *Controller) !qt.QVariant {
        var values: std.ArrayList(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        defer for (values.items) |value| value.delete();
        try values.ensureTotalCapacity(allocator, self.paths.items.len);
        for (self.paths.items) |path| values.appendAssumeCapacity(try models.queued(path));
        return models.list(values.items);
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            const value = switch (@as(Field, @enumFromInt(index))) {
                .presetsRegistry => pointer(registry.Registry.qt_class_name ++ "*", self.source),
                .presets => try self.presetList(false),
                .templates => try self.presetList(true),
                .selectedPreset => pointer(presets.pointer_name, self.selected),
                .presetCompatiblePrinterTypes => try self.compatible(),
                .printer => pointer("QObject*", self.printer),
                .modelData => try self.modelData(),
            };
            defer value.delete();
            const meta = value.metaType();
            defer meta.delete();
            meta.destruct2(args[0].?);
            if (meta.construct22(args[0].?, value.constData()) == null) return error.PresetPickerValueCopyFailed;
        } else if (call == Call.WriteProperty) {
            const address = qml.arg(?*anyopaque, args, 0).*;
            const next: ?qt.QObject = if (address) |value| .{ .ptr = @ptrCast(value) } else null;
            switch (@as(Field, @enumFromInt(index))) {
                .presetsRegistry => try self.setRegistry(next),
                .selectedPreset => try self.select(next),
                .printer => try self.setPrinter(next),
                else => unreachable,
            }
        } else if (call == Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |_| {
                Object.emit(self.object, index, args[0..1]);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .qml_selectWorkingPreset, .onRegistryChanged => try self.selectWorking(),
                .qml_addModelPaths, .qml_deleteModel => {
                    const meta = qt.QMetaType.fromName(if (index == @intFromEnum(Method.qml_addModelPaths)) "QList<QUrl>" else models.name);
                    defer meta.delete();
                    const value = qt.QVariant.new44(meta, args[1].?);
                    defer value.delete();
                    if (index == @intFromEnum(Method.qml_addModelPaths)) try self.addPaths(value) else try self.deleteModel(value);
                },
                .qml_tryPreselectingPreset => {
                    const address = qml.arg(?*anyopaque, args, 1).*;
                    try self.preselect(if (address) |value| .{ .ptr = @ptrCast(value) } else null);
                },
                .qml_deletePreset => {
                    const source = self.source orelse return;
                    const address = qml.arg(?*anyopaque, args, 1).* orelse return;
                    const id = (try presets.state(.{ .ptr = @ptrCast(address) })).properties[0];
                    const text = id.toString(allocator);
                    defer allocator.free(text);
                    const uuid = qt.QUuid.new6(text);
                    defer uuid.delete();
                    const identity = qt.QVariant.new29(uuid);
                    defer identity.delete();
                    const result = try qml.invoke(source, "deleteCustomPreset(QUuid)", &.{identity});
                    defer result.delete();
                    if (result.toBool()) self.emit(.presetsChanged);
                },
                .registryDestroyed => {
                    self.source = null;
                    disconnect(&self.source_connection);
                },
                .selectionDestroyed => {
                    self.selected = null;
                    disconnect(&self.selection_connection);
                },
                .printerDestroyed => {
                    self.printer = null;
                    disconnect(&self.printer_connection);
                },
            }
        }
    }
};

fn disconnect(connection: *?qt.QMetaObject__Connection) void {
    if (connection.*) |value| {
        _ = qt.QObject.disconnect5(value);
        value.delete();
        connection.* = null;
    }
}
fn emptyMachines() !qt.QVariant {
    const empty = qt.QVariant.new20(&.{});
    defer empty.delete();
    return catalog.machineList(empty);
}
fn same(a: ?qt.QObject, b: ?qt.QObject) bool {
    return (if (a) |value| value.ptr else null) == (if (b) |value| value.ptr else null);
}
fn pointer(name: [:0]const u8, target: ?qt.QObject) qt.QVariant {
    const meta = qt.QMetaType.fromName(name);
    defer meta.delete();
    var address = if (target) |value| value.ptr else null;
    return qt.QVariant.new44(meta, @ptrCast(&address));
}
fn objectValue(value: qt.QVariant) ?qt.QObject {
    const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData() orelse return null))).* orelse return null;
    return .{ .ptr = @ptrCast(address) };
}
fn mapField(value: qt.QVariant, key: []const u8) qt.QVariant {
    var map = value.toMap(allocator);
    defer {
        for (map.keys()) |name| allocator.free(name);
        for (map.values()) |entry| entry.delete();
        map.deinit(allocator);
    }
    return if (map.get(key)) |entry| qt.QVariant.new3(entry) else qt.QVariant.new();
}
fn equal(a: qt.QVariant, b: qt.QVariant) bool {
    if (a.typeId() != b.typeId()) return false;
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}
