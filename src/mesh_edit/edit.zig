//! Mesh-edit entry points: the original camera pose in the SDK user frame and native edit sessions.
const qt = @import("libqt6zig");

pub const Frame = extern struct {
    coordinates: [12]f32,
    model_to_user: [16]f32,
};
comptime {
    if (@sizeOf(Frame) != 112) @compileError("Unexpected mesh-edit camera frame ABI");
}
extern fn preform_mesh_edit_look_at(usize, qt.QObject, *const [3]f32, *const [3]f32, *const [3]f32) callconv(.c) c_int;
pub extern fn preform_models_select_label(usize, qt.QObject, *const anyopaque, *const anyopaque, *const anyopaque, ?*Frame) callconv(.c) c_int;
pub extern fn preform_project_open_edit(usize, qt.QObject, qt.QObject, *const [16]u8, *const [16]u8, c_int, ?*Frame) callconv(.c) c_int;

fn components(vector: qt.QVector3D) [3]f32 {
    return .{ vector.x(), vector.y(), vector.z() };
}

fn snapped(vector: qt.QVector3D) [3]f32 {
    const values = components(vector);
    const axis: usize = if (@abs(values[0]) >= @abs(values[1]) and @abs(values[0]) >= @abs(values[2])) 0 else if (@abs(values[1]) >= @abs(values[2])) 1 else 2;
    var direction: [3]f32 = @splat(0);
    direction[axis] = values[axis];
    const raw = qt.QVector3D.new5(direction[0], direction[1], direction[2]);
    defer raw.delete();
    const unit = raw.normalized();
    defer unit.delete();
    return components(unit);
}

pub fn focus(base: usize, manager: qt.QObject, frame: *const Frame) !void {
    // constData() is column-major; QMatrix4x4's float-array constructor reads rows.
    var rows: [16]f32 = undefined;
    for (0..4) |row| for (0..4) |column| {
        rows[row * 4 + column] = frame.model_to_user[column * 4 + row];
    };
    const matrix = qt.QMatrix4x4.new5(&rows[0]);
    defer matrix.delete();
    const local_up = qt.QVector3D.new5(frame.coordinates[3], frame.coordinates[4], frame.coordinates[5]);
    defer local_up.delete();
    const local_normal = qt.QVector3D.new5(frame.coordinates[6], frame.coordinates[7], frame.coordinates[8]);
    defer local_normal.delete();
    const local_center = qt.QVector3D.new5(frame.coordinates[9], frame.coordinates[10], frame.coordinates[11]);
    defer local_center.delete();
    const mapped_up = matrix.mapVector(local_up);
    defer mapped_up.delete();
    const mapped_normal = matrix.mapVector(local_normal);
    defer mapped_normal.delete();
    const normalized_up = mapped_up.normalized();
    defer normalized_up.delete();
    const normalized_normal = mapped_normal.normalized();
    defer normalized_normal.delete();
    const center = matrix.map3(local_center);
    defer center.delete();
    const target = components(center);
    const normal = snapped(normalized_normal);
    var up = snapped(normalized_up);
    // Original fallback for downward Z and the two snapped XY axis pairs.
    if ((up[0] == 0 and up[1] == 0 and up[2] == -1) or
        (@abs(up[0]) == 1 and @abs(normal[1]) == 1) or
        (@abs(up[1]) == 1 and @abs(normal[0]) == 1)) up = .{ 0, 0, 1 };
    const eye: [3]f32 = .{ target[0] + normal[0], target[1] + normal[1], target[2] + normal[2] };
    if (preform_mesh_edit_look_at(base, manager, &eye, &target, &up) != 1)
        return error.NativeMeshEditCameraFailed;
}
