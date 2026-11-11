//! Native project tasks shared by desktop controllers.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(ProjectTasks);
const preview = @import("preview.zig");
const Method = enum(i32) { save, save_selected, duplicate, rename, preview, save_with_thumbnails, set_project_name, remove, switch_volume, change_setting, callback_task, push_scene, push_to_active };

extern fn preform_make_project_save_task(usize, *anyopaque, *const anyopaque, *anyopaque, ?[*]const i32, usize, ?[*]const ?*anyopaque, usize, ?*const anyopaque) callconv(.c) ?*anyopaque;

pub const ProjectTasks = struct {
    saver: Saver = .{},

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "ProjectTasks");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "saveProject(QUrl)", "saveProject(QUrl,QVariantList)" }) |signature| {
            const method = builder.addSlot(signature);
            method.setReturnType("QObject*");
            method.delete();
        }
        const duplicate = builder.addSlot("duplicateBuildVolume(int)");
        duplicate.setReturnType("int");
        duplicate.delete();
        const rename = builder.addSlot("renameBuildVolume(int,QString)");
        rename.delete();
        const render = builder.addSlot("savePreview(int,QUrl,int)");
        render.setReturnType("bool");
        render.delete();
        const thumbnails = builder.addSlot("saveProject(QUrl,QVariantList,bool)");
        thumbnails.setReturnType("QObject*");
        thumbnails.delete();
        const name = builder.addSlot("setProjectName(QString)");
        name.delete();
        inline for (.{ "removeBuildVolume(int)", "switchToBuildVolume(int)" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        const setting = builder.addMethod2("changePrintSetting(int,QObject*)", "bool");
        setting.delete();
        const callback = builder.addMethod2("callbackTask(QString,QObject*,QString)", "QObject*");
        callback.delete();
        const push = builder.addMethod2("pushScene(QObject*,QString)", "bool");
        push.delete();
        const active = builder.addMethod2("pushToActiveBuildVolume(PreForm::Core::QmlScene*,QString)", "void");
        active.setParameterNames(allocator, &.{ "scene", "message" });
        active.delete();
    }

    pub fn init(_: qt.QObject) !*ProjectTasks {
        const self = try allocator.create(ProjectTasks);
        self.* = .{};
        return self;
    }

    pub fn deinit(self: *ProjectTasks) void {
        self.saver.deinit();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *ProjectTasks, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        const configured = try native_context.get();
        if (method == .push_scene or method == .push_to_active) {
            if (method == .push_scene and args[0] != null) qml.arg(bool, args, 0).* = false;
            const pointer = qml.arg(?*anyopaque, args, 1).* orelse return;
            const object = qt.QObject{ .ptr = @ptrCast(pointer) };
            if (!object.inherits("PreForm::Core::QmlScene")) return;
            const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
            const active = info.property("activeBuildVolumeIndex");
            defer active.delete();
            const label = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
            defer label.delete();
            const text = label.toString(allocator);
            defer allocator.free(text);
            const result = try @import("history.zig").pushScene(object, active.toInt(), text);
            if (method == .push_scene and args[0] != null) qml.arg(bool, args, 0).* = result;
            return;
        }
        if (method == .callback_task) {
            const diagnostic = qt.QVariant.new24("");
            defer diagnostic.delete();
            const result = try @import("../task/callback.zig").create(args[1].?, qml.arg(?*anyopaque, args, 2).*, args[3].?, diagnostic);
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = result else if (result) |handle| (qt.QObject{ .ptr = @ptrCast(handle) }).delete();
            return;
        }
        if (method == .set_project_name) {
            configured.library.function(.set_project_name)(configured.scene_manager, args[1].?);
            return;
        }
        if (method == .save or method == .save_selected or method == .save_with_thumbnails) {
            qml.arg(?*anyopaque, args, 0).* = null;
            const destination = qt.QUrl{ .ptr = @ptrCast(args[1].?) };
            const selection = if (method == .save) null else qml.variant(qt.qmetatype_enums.Type.QVariantList, args[2].?);
            defer if (selection) |value| value.delete();
            qml.arg(?*anyopaque, args, 0).* = try self.saver.save(destination, selection, .{
                .render_thumbnails = method == .save_with_thumbnails and qml.arg(bool, args, 3).*,
            });
            return;
        }
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const count_value = info.property("buildVolumeCount");
        defer count_value.delete();
        const volume_count = count_value.toInt();
        if (method == .change_setting) {
            qml.arg(bool, args, 0).* = false;
            const volume = qml.arg(i32, args, 1).*;
            if (volume < 0 or volume >= volume_count) return error.InvalidBuildVolume;
            qml.arg(bool, args, 0).* = try @import("history.zig").changePrintSetting(volume, qml.arg(?*anyopaque, args, 2).*);
            return;
        }
        if (method == .preview) {
            qml.arg(bool, args, 0).* = false;
            const volume = qml.arg(i32, args, 1).*;
            if (volume < 0 or volume >= volume_count) return error.InvalidBuildVolume;
            const destination = qt.QUrl{ .ptr = @ptrCast(args[2].?) };
            if (!destination.isLocalFile()) return error.ProjectDestinationMustBeLocal;
            const mode: preview.Mode = switch (qml.arg(i32, args, 3).*) {
                0 => .build_volume,
                1 => .all_models,
                2 => .visible_models,
                else => return error.InvalidPreviewMode,
            };
            const image = try self.saver.renderVolume(configured, volume, mode);
            defer image.delete();
            if (image.isNull()) return;
            const path = destination.toLocalFile(allocator);
            defer allocator.free(path);
            qml.arg(bool, args, 0).* = image.save(path);
            return;
        }
        if (method == .duplicate or method == .rename or method == .remove or method == .switch_volume) {
            const volume = qml.arg(i32, args, 1).*;
            if (volume < 0 or volume >= volume_count) return error.InvalidBuildVolume;
            const history = @import("history.zig");
            const name = if (method == .rename) qml.variant(qt.qmetatype_enums.Type.QString, args[2].?) else null;
            defer if (name) |value| value.delete();
            const accepted = try history.changeVolume(switch (method) {
                .duplicate => .duplicate,
                .rename => .rename,
                .remove => .remove,
                .switch_volume => .switch_volume,
                else => unreachable,
            }, volume, name);
            if (method == .duplicate) qml.arg(i32, args, 0).* = if (accepted) volume_count else -1;
            return;
        }
        unreachable;
    }
};

pub const SaveOptions = struct {
    render_thumbnails: bool = false,
    project_name: ?[]const u8 = null,
};

// Shared native task creation for the low-level adapter and desktop controller.
pub const Saver = struct {
    preview_renderer: ?preview.Renderer = null,

    pub fn deinit(self: *Saver) void {
        if (self.preview_renderer) |renderer| renderer.deinit();
        self.preview_renderer = null;
    }

    pub fn save(self: *Saver, destination: qt.QUrl, selected: ?qt.QVariant, options: SaveOptions) !*anyopaque {
        const configured = try native_context.get();
        if (!destination.isLocalFile()) return error.ProjectDestinationMustBeLocal;
        const info = qt.QObject{ .ptr = @ptrCast(configured.project_info) };
        const count_value = info.property("buildVolumeCount");
        defer count_value.delete();
        const volume_count = count_value.toInt();
        var selection = try selectedVolumes(selected, volume_count);
        defer selection.deinit(allocator);
        var images: std.ArrayList(?*anyopaque) = .empty;
        defer {
            for (images.items) |pointer| (qt.QImage{ .ptr = @ptrCast(pointer) }).delete();
            images.deinit(allocator);
        }
        if (options.render_thumbnails) {
            const count: usize = if (selection.items.len > 0) selection.items.len else @intCast(volume_count);
            for (0..count) |position| {
                const volume = if (selection.items.len > 0) selection.items[position] else @as(i32, @intCast(position));
                const image = try self.renderVolume(configured, volume, .visible_models);
                errdefer image.delete();
                try images.append(allocator, @ptrCast(image.ptr));
            }
        }
        const library = configured.library;
        const project = library.function(.project_context)(configured.project_info);
        const name = if (options.project_name) |text| qt.QVariant.new24(text) else null;
        defer if (name) |value| value.delete();
        const task = preform_make_project_save_task(
            library.base,
            configured.api,
            project,
            @ptrCast(destination.ptr),
            selection.items.ptr,
            selection.items.len,
            images.items.ptr,
            images.items.len,
            if (name) |value| value.constData() else null,
        ) orelse return error.ProjectTaskCreationFailed;
        qt.QJSEngine.setObjectOwnership(qt.QObject{ .ptr = @ptrCast(task) }, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return task;
    }

    fn renderVolume(self: *Saver, configured: native_context.Context, volume: i32, mode: preview.Mode) !qt.QImage {
        if (self.preview_renderer == null) self.preview_renderer = try preview.Renderer.create();
        const scene = configured.library.function(.scene_for_volume)(configured.scene_manager, volume);
        return self.preview_renderer.?.render(configured.library, scene, mode);
    }
};

/// Keep the desktop selection policy shared by both native save entry points.
pub fn selectedVolumes(selected: ?qt.QVariant, volume_count: i32) !std.ArrayList(i32) {
    var selection: std.ArrayList(i32) = .empty;
    errdefer selection.deinit(allocator);
    if (selected) |list| {
        const values = list.toList(allocator);
        defer {
            for (values) |value| value.delete();
            allocator.free(values);
        }
        for (values) |value| {
            var valid = false;
            const volume = value.toInt1(&valid);
            if (valid and volume >= 0 and volume < volume_count)
                try selection.append(allocator, volume);
        }
    }
    return selection;
}
