//! Authoritative printer types and presentation from the pinned SDK.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
extern fn preform_printer_type_details(usize, qt.QObject, *const anyopaque, *anyopaque) callconv(.c) bool;
extern fn preform_machine_model_list(*const anyopaque, *anyopaque) callconv(.c) bool;
extern fn preform_printer_type_name(usize, *const anyopaque, *anyopaque) callconv(.c) bool;
extern fn preform_printer_camera_policy(usize, *const anyopaque, *c_int, *bool, *f64) callconv(.c) c_int;
extern fn preform_cloud_queue_has_machine(usize, qt.QObject, qt.QVariant, *bool) callconv(.c) c_int;

pub fn queueHasAnyPresent(queue: qt.QObject, machines: qt.QVariant) !bool {
    if (!std.mem.eql(u8, machines.typeName(), "QList<PreForm::MachineTypeModel>")) return error.ExpectedMachineTypeModelList;
    const values = machines.toList(allocator);
    defer allocator.free(values);
    defer for (values) |value| value.delete();
    const library = try native_context.library();
    for (values) |machine| {
        var present = false;
        if (preform_cloud_queue_has_machine(library.base, queue, machine, &present) != 1)
            return error.NativeCloudQueueMachineLookupFailed;
        if (present) return true;
    }
    return false;
}

pub const CameraPolicy = struct {
    stream_available: bool,
    snapshot_mode: bool,
    rtsp: bool,
    aspect_ratio: f64,
};
pub fn cameraPolicy(machine: qt.QVariant) !CameraPolicy {
    var family: c_int = 0;
    var available = false;
    var aspect: f64 = 0;
    const library = try native_context.library();
    switch (preform_printer_camera_policy(library.base, @ptrCast(machine.ptr), &family, &available, &aspect)) {
        1 => {},
        0 => return error.ExpectedMachineTypeModel,
        else => return error.NativePrinterCameraPolicyFailed,
    }
    // The pinned desktop selects Form4 snapshots (family 2) and Strickland
    // RTSP (family 4). Other camera-capable families use the Fuse video view.
    return .{ .stream_available = available, .snapshot_mode = family == 2, .rtsp = family == 4, .aspect_ratio = aspect };
}

pub fn nameForMachine(machine: qt.QVariant) !qt.QVariant {
    const library = try native_context.library();
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (!preform_printer_type_name(library.base, @ptrCast(machine.ptr), @ptrCast(result.ptr))) return error.NativePrinterTypeNameFailed;
    return result;
}

pub fn machineList(input: qt.QVariant) !qt.QVariant {
    if (input.typeId() != Type.QVariantList) return error.ExpectedMachineVariantList;
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (!preform_machine_model_list(input.constData().?, @ptrCast(result.ptr))) return error.NativeMachineListConversionFailed;
    return result;
}

pub fn sameMachine(first: qt.QVariant, second: qt.QVariant) bool {
    if (!std.mem.eql(u8, first.typeName(), "PreForm::MachineTypeModel") or !std.mem.eql(u8, second.typeName(), "PreForm::MachineTypeModel")) return false;
    const meta = first.metaType();
    defer meta.delete();
    return meta.equals(first.constData(), second.constData());
}

pub fn sources(machines: qt.QVariant) !qt.QVariant {
    if (!std.mem.eql(u8, machines.typeName(), "QList<PreForm::MachineTypeModel>")) return error.ExpectedMachineTypeModelList;
    return qml.invoke(try native_context.pluginManager(), "qml_getProductNameAndCategorizedMachineIds(QList<PreForm::MachineTypeModel>)", &.{machines});
}
pub fn details(source: ?qt.QObject, printer: qt.QVariant) !qt.QVariant {
    const library = try native_context.library();
    const meta = qt.QMetaType.new4(Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (!preform_printer_type_details(library.base, source orelse .{ .ptr = null }, @ptrCast(printer.ptr), result.data().?)) return error.NativePrinterTypeDetailsFailed;
    return result;
}

/// Owning snapshots retain the native type gadget and supported machine models.
pub fn load(source: ?qt.QObject, machines: qt.QVariant) !qt.QVariant {
    const input = try sources(machines);
    defer input.delete();
    const types = input.toList(allocator);
    defer allocator.free(types);
    defer for (types) |printer| printer.delete();
    var rows: std.ArrayList(qt.QVariant) = .empty;
    defer rows.deinit(allocator);
    defer for (rows.items) |row| row.delete();
    for (types) |printer| {
        const presentation = try details(source, printer);
        defer presentation.delete();
        var fields = presentation.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        // Keep the result's original owning map separate from borrowed fields.
        var values: std.array_hash_map.String(qt.QVariant) = .empty;
        defer values.deinit(allocator);
        for (fields.keys(), fields.values()) |key, value| try values.put(allocator, key, value);
        try values.put(allocator, "printerType", printer);
        const row = qt.QVariant.new22(allocator, values);
        errdefer row.delete();
        try rows.append(allocator, row);
    }
    return qt.QVariant.new20(rows.items);
}
