//! Immutable source-tab values; Qt owns their copies, reflection and QDir equality.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;
extern fn preform_editor_source_tab(*const anyopaque, *const anyopaque, c_int, ?*const anyopaque, qt.QVariant) callconv(.c) c_int;
extern fn preform_editor_source_directory(qt.QVariant, qt.QVariant) callconv(.c) c_int;
extern fn preform_editor_source_value(qt.QVariant, qt.QVariant) callconv(.c) c_int;

pub const Source = enum(c_int) { formlabs = 0, custom = 1 };

/// Match QVariant::value in the original setters, including its default on failure.
pub fn fromVariant(input: qt.QVariant) !qt.QVariant {
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_editor_source_value(input, result) != 1) return error.EditorSourceTabConversionFailed;
    return result;
}

pub fn builtin(source: Source) !qt.QVariant {
    const label = if (source == .custom) "My Settings" else "Formlabs Settings";
    const translated = qt.QCoreApplication.translate(allocator, "QObject", label);
    defer allocator.free(translated);
    return create(translated, label, source, null);
}

pub fn configurable(path: []const u8) !qt.QVariant {
    const dir = qt.QDir.new4(path);
    defer dir.delete();
    return fromDirectory(dir);
}

/// Preserve the SDK directory's filters and sorting as well as its path.
pub fn fromDirectory(dir: qt.QDir) !qt.QVariant {
    const name = dir.dirName(allocator);
    defer allocator.free(name);
    return create(name, "Configurable Source Dir", .custom, dir);
}

fn create(title: []const u8, logging_name: []const u8, source: Source, folder: ?qt.QDir) !qt.QVariant {
    const title_value = qt.QVariant.new24(title);
    defer title_value.delete();
    const log_value = qt.QVariant.new24(logging_name);
    defer log_value.delete();
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_editor_source_tab(title_value.constData().?, log_value.constData().?, @intFromEnum(source), if (folder) |value| @ptrCast(value.ptr) else null, result) != 1)
        return error.EditorSourceTabCreationFailed;
    return result;
}

/// Built-in tabs have no directory. Returned local URLs own their value.
pub fn directory(tab: qt.QVariant) !qt.QVariant {
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_editor_source_directory(tab, result) != 1) return error.ExpectedEditorSourceTab;
    return result;
}
