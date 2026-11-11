//! Audited C++ entry points for the pinned upstream binary.
const std = @import("std");
const registry = @import("server_registry");
const Shared = @import("shared.zig").Shared;

pub const Initializer = *const fn () callconv(.c) void;
pub const SingletonGetter = *const fn () callconv(.c) *anyopaque;
const SharedFactory = *const fn (*Shared) callconv(.c) void;
const RegistryGetter = *const fn (*Shared, *anyopaque) callconv(.c) void;

pub const Bounds = extern struct { min: [3]f32, max: [3]f32 };
pub const Scene = extern struct { storage: [0x218]u8 align(8) };
// The largest returned format descriptor is ModelFileFormatMetadata (0x50).
// Other descriptors occupy 0x48 bytes. All have an owning, virtual destructor.
pub const FileFormat = extern struct { storage: [0x50]u8 align(8) };
const QtValueResult = *const fn (*anyopaque) callconv(.c) void;
const QtNamesResult = *const fn (*anyopaque, bool) callconv(.c) void;
const QtUrlPredicate = *const fn (*const anyopaque) callconv(.c) bool;
const FormatFactory = *const fn (*FileFormat) callconv(.c) void;
const FormatString = *const fn (*anyopaque, *const FileFormat) callconv(.c) void;
const BoundsSettings = extern struct { storage: [8]usize };

// Empty optional<QString> followed by optional<shared_ptr<I_Printer>>.
// Keeping both disengaged delegates the initial printer choice to upstream.
pub const PrinterPreferences = extern struct {
    name: [4]usize = @splat(0),
    printer: [3]usize = @splat(0),
};

pub const Workspace = enum(c_int) { default = 0, dental = 1 };
pub const MaterialLoadMode = enum(c_int) { immediate = 0, deferred = 1 };

pub fn coreScene(qml_scene: *anyopaque) *anyopaque {
    // QmlScene::getBuildVolumeHeight_mm reads this COW payload before calling
    // Core::Scene methods. The loader verifies the binary before using this ABI.
    // src/scene/object.hpp states the same layout for C++ bridges. Callers
    // validate the QmlScene class first.
    const Prefix = extern struct {
        qobject: [2]usize,
        cow_control: usize,
        scene: *anyopaque,
    };
    return @as(*const Prefix, @ptrCast(@alignCast(qml_scene))).scene;
}

const Signatures = struct {
    pub const material_icon_color = *const fn (*const anyopaque) callconv(.c) *const anyopaque;
    pub const initialize_application = Initializer;
    pub const initialize_fonts = Initializer;
    pub const create_plugin_manager = SharedFactory;
    pub const register_plugin_manager = *const fn (*anyopaque) callconv(.c) void;
    pub const create_dashboard = SharedFactory;
    pub const initialize_dashboard = *const fn (*anyopaque, bool, bool) callconv(.c) void;
    pub const create_logger = *const fn (*?*anyopaque) callconv(.c) void;
    pub const create_api = *const fn (*?*anyopaque, *Shared, *Shared, *Shared, MaterialLoadMode) callconv(.c) void;
    pub const material_registry = RegistryGetter;
    pub const print_settings_api = RegistryGetter;
    pub const print_settings_registry = RegistryGetter;
    pub const construct_scene_manager = *const fn (*anyopaque, *Shared, *Shared, *Shared, Workspace, *PrinterPreferences, bool, ?*anyopaque) callconv(.c) void;
    pub const construct_project_info = *const fn (*anyopaque, *Shared, ?*anyopaque) callconv(.c) void;
    pub const construct_camera_manager = *const fn (*anyopaque, *const Bounds) callconv(.c) void;
    pub const interpolate_camera_pose = @import("../qt/abi.zig").PoseInterpolator;
    pub const bounds_settings = *const fn (*BoundsSettings, *const anyopaque) callconv(.c) void;
    pub const build_volume_box = *const fn (*Bounds, *const BoundsSettings) callconv(.c) void;
    pub const set_camera_bounds = *const fn (*anyopaque, Bounds) callconv(.c) void;
    pub const copy_core_scene = *const fn (*anyopaque, *const anyopaque) callconv(.c) void;
    pub const destroy_core_scene = *const fn (*anyopaque) callconv(.c) void;
    pub const core_scene_empty = *const fn (*const anyopaque) callconv(.c) bool;
    pub const core_scene_equal = *const fn (*const anyopaque, *const anyopaque) callconv(.c) bool;
    pub const copy_material_provider = *const fn (*anyopaque, *const anyopaque) callconv(.c) void;
    pub const destroy_scene_and_knobs = *const fn (*anyopaque) callconv(.c) void;
    pub const copy_shared_count = *const fn (*?*anyopaque, *const ?*anyopaque) callconv(.c) void;
    pub const release_shared_count = *const fn (*anyopaque) callconv(.c) void;
    pub const project_context = *const fn (*anyopaque) callconv(.c) *const anyopaque;
    pub const build_volume_display_name = *const fn (*anyopaque, *const anyopaque, usize) callconv(.c) void;
    pub const scene_for_volume = *const fn (*anyopaque, i32) callconv(.c) *const anyopaque;
    pub const build_volume_name = *const fn (*anyopaque, *anyopaque, i32) callconv(.c) void;
    pub const project_display_name = *const fn (*anyopaque, *const anyopaque) callconv(.c) void;
    pub const set_project_name = *const fn (*anyopaque, *const anyopaque) callconv(.c) void;
    pub const model_file_filters = QtValueResult;
    pub const scene_file_filters = QtValueResult;
    pub const material_import_filters = QtValueResult;
    pub const material_export_filters = QtValueResult;
    pub const scene_file_extensions = QtValueResult;
    pub const supported_material_file = QtUrlPredicate;
    pub const supported_model_file = QtUrlPredicate;
    pub const supported_cad_file = QtUrlPredicate;
    pub const model_file_short_names = QtNamesResult;
    pub const scene_file_short_names = QtNamesResult;
    pub const form_file_metadata = FormatFactory;
    pub const stl_file_metadata = FormatFactory;
    pub const fps_file_metadata = FormatFactory;
    pub const format_short_name = FormatString;
    pub const format_file_filter = FormatString;
    pub const model_format_file_filter = FormatString;
    pub const format_matches_url = *const fn (*const FileFormat, *const anyopaque) callconv(.c) bool;
};

pub const Library = struct {
    base: usize,

    pub fn printerBoundingBox(self: Library, scene: *anyopaque) Bounds {
        // Mirror the pinned Scene::printerBounds call's MaterialSettings access
        // and trivial stack temporary, then request the bounding box explicitly.
        // Scene::printerBounds itself returns an owning build-volume object.
        const material_settings: *const anyopaque = @ptrFromInt(@intFromPtr(scene) + 0x108);
        var settings: BoundsSettings align(16) = undefined;
        self.function(.bounds_settings)(&settings, material_settings);
        var bounds: Bounds = undefined;
        self.function(.build_volume_box)(&bounds, &settings);
        return bounds;
    }

    pub fn function(self: Library, comptime name: std.meta.DeclEnum(Signatures)) @field(Signatures, @tagName(name)) {
        return self.pointer(@field(Signatures, @tagName(name)), @field(registry.lifecycle, @tagName(name)));
    }

    pub fn pointer(self: Library, comptime T: type, offset: usize) T {
        return @ptrFromInt(self.base + offset);
    }
};
