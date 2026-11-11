//! Native powder statistics for report/cost adapters, with actual scene settings.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const registry = @import("server_registry");
const native = @import("../native/abi.zig");
const allocator = std.heap.c_allocator;

const Parameters = extern struct {
    unfused: f64,
    fused: f64,
    preprint: f64,
    postprint: f64,
};
extern fn preform_create_sls_usage(usize, *const anyopaque, *const anyopaque, *Parameters) callconv(.c) ?*anyopaque;

pub const Statistics = struct {
    powderDensityUnfused_gpcm3: f64,
    powderDensityFused_gpcm3: f64,
    preprintPowder_g: f64,
    postprintPowder_g: f64,
    massOfTotalPowderUse_g: f64,
    volumeOfTotalPowderUse_mL: f64,
    massOfSinteredPowder_g: f64,
    volumeOfSinteredPowderUse_mL: f64,
    massOfTotalUnsinteredPowder_g: f64,
    volumeOfTotalUnsinteredPowder_mL: f64,
    massPackingDensity: f64,
    volumetricPackingDensity: f64,
    massOfSelectedModels_g: f64,
    volumeOfSelectedModels_mL: f64,

    pub fn toVariant(self: Statistics) !qt.QVariant {
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer {
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        inline for (std.meta.fields(Statistics)) |field| {
            const value = qt.QVariant.new9(@field(self, field.name));
            errdefer value.delete();
            try fields.put(allocator, field.name, value);
        }
        return qt.QVariant.new22(allocator, fields);
    }
};

pub fn statistics(scene: qt.QObject) !?Statistics {
    if (!scene.inherits("PreForm::Core::QmlScene")) return null;
    const machine = scene.property("machineTypeIdString");
    defer machine.delete();
    const metadata = try qml.invoke(try native_context.pluginManager(), "qml_getMachineTypeMetadataWithMachineTypeId(QString)", &.{machine});
    defer metadata.delete();
    const sla = try qml.gadgetProperty(metadata, "isSLAOrUnknown");
    defer sla.delete();
    const sls = try qml.gadgetProperty(metadata, "isSLSOrUnknown");
    defer sls.delete();
    if (!sls.toBool() or sla.toBool()) return null;
    const library = try native_context.library();
    const type_offset = comptime blk: {
        for (registry.types) |entry| {
            if (std.mem.eql(u8, entry.uri, "LibPreForm.Native") and std.mem.eql(u8, entry.name, "SLSMaterialUsageCalculator"))
                break :blk entry.meta_type;
        }
        @compileError("Native SLS calculator descriptor is missing");
    };
    var parameters: Parameters = undefined;
    const pointer = preform_create_sls_usage(
        library.base,
        library.pointer(*const anyopaque, type_offset),
        native.coreScene(@ptrCast(scene.ptr)),
        &parameters,
    ) orelse return error.NativeMaterialUsageCreationFailed;
    const calculator = qt.QObject{ .ptr = @ptrCast(pointer) };
    defer calculator.delete();
    inline for (std.meta.fields(Parameters)) |field| {
        const value = @field(parameters, field.name);
        if (!std.math.isFinite(value) or value < 0) return error.InvalidNativeMaterialUsageParameters;
    }
    if (parameters.unfused == 0 or parameters.fused == 0) return error.InvalidNativeMaterialUsageParameters;
    const property = calculator.metaObject().property(calculator.metaObject().indexOfProperty("scene"));
    defer property.delete();
    const scene_value = qml.variant(property.userType(), @ptrCast(&scene.ptr));
    defer scene_value.delete();
    const fused = qt.QVariant.new9(parameters.fused);
    defer fused.delete();
    const unfused = qt.QVariant.new9(parameters.unfused);
    defer unfused.delete();
    if (!calculator.setProperty("scene", scene_value) or
        !calculator.setProperty("powderDensityFused_gpcm3", fused) or
        !calculator.setProperty("powderDensityUnfused_gpcm3", unfused)) return error.NativeMaterialUsageConfigurationFailed;
    var result: Statistics = undefined;
    inline for (std.meta.fields(Statistics)) |field| {
        @field(result, field.name) = if (comptime std.mem.eql(u8, field.name, "preprintPowder_g")) parameters.preprint else if (comptime std.mem.eql(u8, field.name, "postprintPowder_g")) parameters.postprint else blk: {
            const value = calculator.property(field.name);
            defer value.delete();
            if (value.typeId() != qt.qmetatype_enums.Type.Double)
                return error.NativeMaterialUsagePropertyUnavailable;
            break :blk value.toDouble();
        };
        if (!std.math.isFinite(@field(result, field.name)) or @field(result, field.name) < 0)
            return error.InvalidNativeMaterialUsage;
    }
    return result;
}
