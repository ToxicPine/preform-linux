//! Native information and owning printer references for the job-setup panel.
const std = @import("std");
const qt = @import("libqt6zig");
const native_context = @import("../../native/context.zig");
const Shared = @import("../../native/shared.zig").Shared;
extern fn preform_register_printer_information_types(usize) callconv(.c) c_int;
extern fn preform_retain_printer(usize, qt.QObject, qt.QObject, *Shared) callconv(.c) c_int;
extern fn preform_printer_information(usize, qt.QObject, qt.QObject, *anyopaque) callconv(.c) c_int;
extern fn preform_find_printer_serial(usize, qt.QObject, *const anyopaque, *const anyopaque, *Shared) callconv(.c) c_int;
extern fn preform_device_material_description(usize, qt.QObject, qt.QObject, *const anyopaque, *anyopaque) callconv(.c) c_int;
extern fn preform_fleet_member_information(usize, qt.QObject, qt.QObject, *anyopaque) callconv(.c) c_int;
extern fn preform_cloud_queue_information(usize, qt.QObject, *anyopaque) callconv(.c) c_int;
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

pub fn registerTypes() !void {
    if (preform_register_printer_information_types((try native_context.library()).base) != 1)
        return error.NativePrinterInformationTypesUnavailable;
}

pub fn retain(provider: qt.QObject, printer: qt.QObject) !Shared {
    const library = try native_context.library();
    var result: Shared = .{};
    return switch (preform_retain_printer(library.base, provider, printer, &result)) {
        1 => result,
        0 => error.NativePrinterNotInProvider,
        else => error.NativePrinterRetentionFailed,
    };
}
pub fn read(provider: qt.QObject, printer: qt.QObject) !qt.QVariant {
    const library = try native_context.library();
    const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (preform_printer_information(library.base, provider, printer, result.data().?) != 1)
        return error.NativePrinterInformationFailed;
    return result;
}

pub fn find(provider: qt.QObject, machine: qt.QVariant, serial: qt.QVariant) !?Shared {
    if (machine.typeId() != qt.qmetatype_enums.Type.QString or serial.typeId() != qt.qmetatype_enums.Type.QString)
        return error.ExpectedPrinterMachineAndSerialStrings;
    var result: Shared = .{};
    return switch (preform_find_printer_serial((try native_context.library()).base, provider, machine.constData().?, serial.constData().?, &result)) {
        1 => result,
        0 => null,
        else => error.NativePrinterLookupFailed,
    };
}
pub fn materialDescription(printer: qt.QObject, code: qt.QVariant) !?qt.QVariant {
    if (code.typeId() != qt.qmetatype_enums.Type.QString) return error.ExpectedMaterialCodeString;
    const result = qt.QVariant.new24("");
    errdefer result.delete();
    switch (preform_device_material_description((try native_context.library()).base, try native_context.materialRegistry(), printer, code.constData().?, result.data().?)) {
        1 => return result,
        0 => {
            result.delete();
            return null;
        },
        else => return error.NativeDeviceMaterialDescriptionFailed,
    }
}
pub fn member(printer: qt.QObject) !qt.QVariant {
    const meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (preform_fleet_member_information((try native_context.library()).base, try native_context.materialRegistry(), printer, result.data().?) != 1)
        return error.NativeFleetMemberInformationFailed;
    return result;
}

pub fn queueState(queue: qt.QObject) !qt.QVariant {
    const meta = qt.QMetaType.new4(Type.QVariantMap);
    defer meta.delete();
    const result = qt.QVariant.new2(meta);
    errdefer result.delete();
    if (preform_cloud_queue_information((try native_context.library()).base, queue, result.data().?) != 1)
        return error.NativeCloudQueueInformationFailed;
    return result;
}
fn releaseMap(fields: *std.array_hash_map.String(qt.QVariant)) void {
    for (fields.keys()) |key| allocator.free(key);
    for (fields.values()) |value| value.delete();
    fields.deinit(allocator);
}
fn stringField(fields: std.array_hash_map.String(qt.QVariant), name: []const u8) !qt.QVariant {
    const value = fields.get(name) orelse return error.NativeCloudQueueFieldMissing;
    if (value.typeId() != Type.QString) return error.ExpectedCloudQueueString;
    return value;
}
pub fn queueGroupId(state: qt.QVariant) !qt.QVariant {
    if (state.typeId() != Type.QVariantMap) return error.ExpectedCloudQueueState;
    var fields = state.toMap(allocator);
    defer releaseMap(&fields);
    return qt.QVariant.new3(try stringField(fields, "dashboard_group_id"));
}

/// The Qt count map omits serials. The SDK's public JSON retains the canonical
/// machine/serial pairs used by the desktop's private map, including duplicates.
pub fn queueMembership(state: qt.QVariant) !qt.QVariant {
    if (state.typeId() != Type.QVariantMap) return error.ExpectedCloudQueueState;
    var fields = state.toMap(allocator);
    defer releaseMap(&fields);
    const printers = fields.get("printers") orelse return error.NativeCloudQueueFieldMissing;
    if (printers.typeId() != Type.QVariantList) return error.ExpectedCloudQueuePrinterList;
    const rows = printers.toList(allocator);
    defer allocator.free(rows);
    defer for (rows) |row| row.delete();
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var grouped: std.array_hash_map.String(std.ArrayList([]const u8)) = .empty;
    for (rows) |row| {
        if (row.typeId() != Type.QVariantMap) return error.ExpectedCloudQueuePrinter;
        var printer = row.toMap(allocator);
        defer releaseMap(&printer);
        const machine = (try stringField(printer, "machine_type_id")).toString(arena);
        const serial = (try stringField(printer, "id")).toString(arena);
        const entry = try grouped.getOrPut(arena, machine);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(arena, serial);
    }
    var result: std.array_hash_map.String(qt.QVariant) = .empty;
    defer result.deinit(allocator);
    defer for (result.values()) |value| value.delete();
    for (grouped.keys(), grouped.values()) |machine, serials| {
        const value = qt.QVariant.new25(allocator, serials.items);
        errdefer value.delete();
        try result.put(allocator, machine, value);
    }
    return qt.QVariant.new22(allocator, result);
}
