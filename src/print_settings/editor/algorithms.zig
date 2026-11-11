//! Algorithm-list policy in Zig; SDK functions own the native value container.
const std = @import("std");
const qt = @import("libqt6zig");
const native_context = @import("../../native/context.zig");
const profiles = @import("../resolver.zig");
const allocator = std.heap.c_allocator;
const algorithm_type = "PreForm::PrintSettings::QmlAlgorithmProfile*";
extern fn preform_editor_set_algorithms(usize, qt.QObject, [*]const qt.QObject, usize) callconv(.c) c_int;
extern fn preform_editor_copy_algorithms(usize, qt.QObject, qt.QObject) callconv(.c) c_int;

pub const Action = enum { save, erase };

/// An absent erase is a no-op. Otherwise the caller owns the changed snapshot.
pub fn prepare(profile: qt.QObject, algorithm: qt.QObject, action: Action) !?qt.QObject {
    if (!profile.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    if (!algorithm.inherits("PreForm::PrintSettings::QmlAlgorithmProfile")) return error.ExpectedNativeAlgorithmProfile;
    const values = profile.property("algorithmProfiles");
    defer values.delete();
    const list_meta = qt.QMetaType.new4(qt.qmetatype_enums.Type.QVariantList);
    defer list_meta.delete();
    if (!values.convert(list_meta)) return error.NativeAlgorithmListUnavailable;
    const rows = values.toList(allocator);
    defer allocator.free(rows);
    defer for (rows) |row| row.delete();
    const id = algorithm.property("id");
    defer id.delete();
    const meta = id.metaType();
    defer meta.delete();
    if (id.typeId() != qt.qmetatype_enums.Type.QUuid) return error.NativeAlgorithmIdTypeMismatch;
    var selected: std.ArrayList(qt.QObject) = .empty;
    defer selected.deinit(allocator);
    // The native getter creates independent JS-owned wrappers with no parent.
    // They have not been exposed to a QML engine; release them after SDK copy.
    var owned: std.ArrayList(qt.QObject) = .empty;
    defer {
        for (owned.items) |object| object.delete();
        owned.deinit(allocator);
    }
    try owned.ensureTotalCapacity(allocator, rows.len);
    var found = false;
    for (rows) |row| {
        if (!std.mem.eql(u8, row.typeName(), algorithm_type)) return error.NativeAlgorithmListTypeMismatch;
        const data = row.constData() orelse return error.NativeAlgorithmListTypeMismatch;
        const address = @as(*const ?*anyopaque, @ptrCast(@alignCast(data))).* orelse return error.ExpectedNativeAlgorithmProfile;
        const current = qt.QObject{ .ptr = @ptrCast(address) };
        if (!current.inherits("PreForm::PrintSettings::QmlAlgorithmProfile")) return error.ExpectedNativeAlgorithmProfile;
        owned.appendAssumeCapacity(current);
        const current_id = current.property("id");
        defer current_id.delete();
        if (current_id.typeId() != id.typeId()) return error.NativeAlgorithmIdTypeMismatch;
        const matches = meta.equals(id.constData(), current_id.constData());
        if (matches and (action == .erase or !found)) {
            found = true;
            if (action == .save) try selected.append(allocator, algorithm);
        } else try selected.append(allocator, current);
    }
    if (!found) {
        if (action == .erase) return null;
        try selected.append(allocator, algorithm);
    }
    const message = qt.QVariant.new24("");
    defer message.delete();
    const address = try profiles.cloneProfile(@ptrCast(profile.ptr), message) orelse return error.NativeEditorSnapshotFailed;
    const snapshot = qt.QObject{ .ptr = @ptrCast(address) };
    errdefer snapshot.delete();
    const library = try native_context.library();
    if (preform_editor_set_algorithms(library.base, snapshot, selected.items.ptr, selected.items.len) != 1)
        return error.NativeAlgorithmListUpdateFailed;
    return snapshot;
}

pub fn copy(target: qt.QObject, source: qt.QObject) !void {
    const library = try native_context.library();
    if (preform_editor_copy_algorithms(library.base, target, source) != 1)
        return error.NativeAlgorithmListCopyFailed;
}
