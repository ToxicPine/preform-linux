//! Owned scene/knob snapshots and the original manufacturing request schema.
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const archive = @import("../project/archive.zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;

extern fn preform_manufacturing_scene_fields(usize, qt.QObject, c_int, qt.QVariant) callconv(.c) c_int;
extern fn preform_manufacturing_upload_metrics(usize, qt.QObject, *[2]f64, *[3]f32) callconv(.c) c_int;
extern fn preform_manufacturing_visible_count(usize, qt.QObject, *c_int) callconv(.c) c_int;

pub const Snapshot = struct {
    archive: archive.Snapshot,

    pub fn capture(library: native.Library, scene: qt.QObject, knobs: qt.QObject) !Snapshot {
        return .{ .archive = try archive.Snapshot.capture(library, scene, knobs) };
    }

    pub fn deinit(self: Snapshot) void {
        self.archive.deinit();
    }

    pub fn visibleCount(self: Snapshot) !usize {
        var count: c_int = 0;
        if (preform_manufacturing_visible_count(self.archive.library.base, self.archive.scene, &count) != 1 or count < 0)
            return error.NativeManufacturingVisibleCountFailed;
        return @intCast(count);
    }

    pub fn description(self: Snapshot, quantity: i32) !qt.QVariant {
        if (quantity <= 0) return error.InvalidManufacturingQuantity;
        const fields_value = qt.QVariant.new();
        defer fields_value.delete();
        if (preform_manufacturing_scene_fields(self.archive.library.base, self.archive.scene, quantity, fields_value) != 1)
            return error.NativeManufacturingSceneDescriptionFailed;
        var fields = fields_value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        const material_scene = self.archive.scene.property("material_SceneKnobs");
        defer material_scene.delete();
        const material = try qml.pointerGadgetProperty(material_scene, "identifier_materialCode");
        defer material.delete();
        const machine = try qml.pointerGadgetProperty(material_scene, "identifier_machineTypeId");
        defer machine.delete();
        // A borrowed view keeps ownership of native map keys and new QStrings
        // separate. QVariant's map constructor makes the returned owning copy.
        var request: std.array_hash_map.String(qt.QVariant) = .empty;
        defer request.deinit(allocator);
        for (fields.keys(), fields.values()) |key, value| try request.put(allocator, key, value);
        try request.put(allocator, "material", material);
        try request.put(allocator, "machineTypeId", machine);
        return qt.QVariant.new22(allocator, request);
    }

    pub fn uploadFields(self: Snapshot) !qt.QVariant {
        var volumes: [2]f64 = undefined;
        var dimensions: [3]f32 = undefined;
        if (preform_manufacturing_upload_metrics(self.archive.library.base, self.archive.scene, &volumes, &dimensions) != 1)
            return error.NativeManufacturingUploadMetricsFailed;
        const description_value = try self.description(1);
        defer description_value.delete();
        const document = qt.QJsonDocument.fromVariant(description_value);
        defer document.delete();
        const json = document.toJson1(allocator, qt.qjsondocument_enums.JsonFormat.Compact);
        defer allocator.free(json);
        const material_scene = self.archive.scene.property("material_SceneKnobs");
        defer material_scene.delete();
        const machine = try qml.pointerGadgetProperty(material_scene, "identifier_machineTypeId");
        const specs = .{
            .{ "file_name", qt.QVariant.new24("scene.form") },
            .{ "file_type", qt.QVariant.new24("FORM") },
            .{ "machine_type_id", machine },
            .{ "volume_ml", decimal(volumes[0] / 1000) },
            .{ "unsupported_volume_ml", decimal(volumes[1] / 1000) },
            .{ "size_width_mm", decimal(dimensions[0]) },
            .{ "size_height_mm", decimal(dimensions[1]) },
            .{ "size_depth_mm", decimal(dimensions[2]) },
            .{ "model_data_blob", qt.QVariant.new24(json) },
        };
        defer inline for (specs) |spec| spec[1].delete();
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        inline for (specs) |spec| try fields.put(allocator, spec[0], spec[1]);
        return qt.QVariant.new22(allocator, fields);
    }
};

fn decimal(value: f64) qt.QVariant {
    const text = qt.QByteArray.number32(allocator, value, 'g', 6);
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}
