//! Checked native project mutations; the caller supplies its runner and provider.
const std = @import("std");
const qt = @import("libqt6zig");
const native_context = @import("../native/context.zig");
const selection = @import("selection.zig");
const allocator = std.heap.c_allocator;
const Id = selection.Id;
const Set = selection.Set;

extern fn preform_project_scene_ids(usize, qt.QObject, c_int, qt.QVariant) callconv(.c) c_int;
extern fn preform_project_item_visible(usize, qt.QObject, *const Id, *bool) callconv(.c) c_int;
extern fn preform_project_select_models(usize, qt.QObject, qt.QObject, i32, ?[*]const Id, usize) callconv(.c) c_int;
extern fn preform_project_rename_item(usize, qt.QObject, qt.QObject, *const Id, *const anyopaque) callconv(.c) c_int;
extern fn preform_project_hide_models(usize, qt.QObject, qt.QObject, ?[*]const Id, usize) callconv(.c) c_int;
extern fn preform_project_move_models(usize, qt.QObject, qt.QObject, ?[*]const Id, usize, i32, i32) callconv(.c) c_int;
extern fn preform_project_reparent_models(usize, qt.QObject, qt.QObject, qt.QObject, i32, ?[*]const Id, usize, ?*const Id, *const anyopaque) callconv(.c) c_int;

fn scene(provider: qt.QObject) !qt.QObject {
    const value = provider.property("scene");
    defer value.delete();
    if (!std.mem.eql(u8, value.typeName(), "PreForm::Core::QmlScene*")) return error.ExpectedProjectScene;
    const storage = value.constData() orelse return error.MissingProjectScene;
    const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(storage))).* orelse return error.MissingProjectScene;
    return .{ .ptr = @ptrCast(pointer) };
}
pub fn ids(provider: qt.QObject, kind: enum(c_int) { selected = 0, hidden = 1, visible_selected = 2 }) !Set {
    const value = qt.QVariant.new();
    defer value.delete();
    if (preform_project_scene_ids((try native_context.library()).base, try scene(provider), @intFromEnum(kind), value) != 1) return error.NativeProjectIdsFailed;
    const values = value.toList(allocator);
    defer allocator.free(values);
    defer for (values) |entry| entry.delete();
    var result: Set = .{};
    errdefer result.deinit(allocator);
    for (values) |entry| {
        if (entry.typeId() != qt.qmetatype_enums.Type.QUuid) return error.ExpectedProjectModelId;
        const id = @as(*const Id, @ptrCast(entry.constData() orelse return error.MissingProjectModelId)).*;
        try result.put(allocator, id, {});
    }
    return result;
}
pub fn visible(provider: qt.QObject, id: Id) !?bool {
    var result: bool = undefined;
    return switch (preform_project_item_visible((try native_context.library()).base, try scene(provider), &id, &result)) {
        1 => result,
        0 => null,
        else => error.NativeProjectVisibilityFailed,
    };
}
pub fn select(runner: qt.QObject, provider: qt.QObject, volume: i32, values: *const Set) !void {
    if (preform_project_select_models((try native_context.library()).base, runner, provider, volume, values.keys().ptr, values.count()) < 0) return error.NativeProjectSelectionFailed;
}
pub fn rename(runner: qt.QObject, provider: qt.QObject, id: Id, name: qt.QVariant) !void {
    if (name.typeId() != qt.qmetatype_enums.Type.QString) return error.ExpectedProjectItemName;
    if (preform_project_rename_item((try native_context.library()).base, runner, provider, &id, name.constData().?) != 1) return error.NativeProjectRenameFailed;
}
pub fn hide(runner: qt.QObject, provider: qt.QObject, values: *const Set) !void {
    if (preform_project_hide_models((try native_context.library()).base, runner, provider, values.keys().ptr, values.count()) != 1) return error.NativeProjectVisibilityFailed;
}
pub fn move(runner: qt.QObject, provider: qt.QObject, values: *const Set, source: i32, destination: i32) !void {
    if (preform_project_move_models((try native_context.library()).base, runner, provider, values.keys().ptr, values.count(), source, destination) < 0) return error.NativeProjectMoveFailed;
}
pub fn reparent(runner: qt.QObject, provider: qt.QObject, snapshot: qt.QObject, volume: i32, values: *const Set, group: ?Id, cross_volume: bool) !void {
    const label = qt.QVariant.new24(if (cross_volume) "Move models into group" else "Move models within build volume");
    defer label.delete();
    if (preform_project_reparent_models((try native_context.library()).base, runner, provider, snapshot, volume, values.keys().ptr, values.count(), if (group) |*id| id else null, label.constData().?) < 0) return error.NativeProjectReparentFailed;
}
