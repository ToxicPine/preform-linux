//! Own the original scene, material, printer, and camera services.
const std = @import("std");
const abi = @import("qt/abi.zig");
const registry = @import("server_registry");
const native = @import("native/abi.zig");
const shared = @import("native/shared.zig");
const Shared = shared.Shared;
const relay = @import("qt/relay.zig");
const cage = @import("part_cage/controller.zig");

pub const Services = struct {
    library: native.Library,
    build_os: Shared = .{},
    dashboard: Shared = .{},
    logger: Shared = .{},
    api: Shared = .{},
    materials: Shared = .{},
    settings_api: Shared = .{},
    settings_registry: Shared = .{},
    scene_manager: Shared = .{},
    project_info: Shared = .{},
    camera_manager: Shared = .{},
    cage_controller: Shared = .{},
    cage_factory: Shared = .{},
    layout_factory: Shared = .{},
    model_edit_factory: Shared = .{},
    auto_orient_factory: Shared = .{},
    scene_factory: Shared = .{},
    duplicate_factory: Shared = .{},

    pub fn create(allocator: std.mem.Allocator, library: native.Library, plugin: *const Shared) !*Services {
        // Signal callbacks borrow this address, so allocate it before connecting.
        const self = try allocator.create(Services);
        errdefer allocator.destroy(self);
        self.* = .{ .library = library };
        errdefer self.release();

        self.build_os = try Shared.fromMetaType(library, registry.objects.build_os, "PreForm::Common::BuildOS");
        library.function(.create_dashboard)(&self.dashboard);
        const dashboard = self.dashboard.object orelse return error.DashboardCreationFailed;
        // Match desktop initialization: remote printers and persistent accounts.
        library.function(.initialize_dashboard)(dashboard, true, true);

        self.logger = try shared.createLogger(library);
        try self.createApi(plugin);
        try self.createScene(plugin);
        try self.connectCamera();
        try self.createSceneTools();
        try self.registerQml();
        @import("native/context.zig").configure(.{
            .library = library,
            .api = self.api.object.?,
            .project_info = self.project_info.object.?,
            .scene_manager = self.scene_manager.object.?,
            .settings_api = self.settings_api.object.?,
            .settings_registry = self.settings_registry.object.?,
            .plugin_manager = plugin.object.?,
            .materials = &self.materials,
        });
        return self;
    }

    pub fn destroy(self: *Services, allocator: std.mem.Allocator) void {
        // Native FORM writers borrow the API from their worker threads.
        @import("project/writer.zig").awaitAll();
        @import("native/context.zig").configure(null);
        self.release();
        allocator.destroy(self);
    }

    fn createApi(self: *Services, plugin: *const Shared) !void {
        const library = self.library;
        // Native by-value shared_ptr arguments need independent references.
        var plugin_argument = plugin.clone(library);
        defer plugin_argument.release(library);
        var dashboard_argument = self.dashboard.clone(library);
        defer dashboard_argument.release(library);
        var logger_argument = self.logger.clone(library);
        defer logger_argument.release(library);
        var owned_api: ?*anyopaque = null;
        library.function(.create_api)(&owned_api, &plugin_argument, &dashboard_argument, &logger_argument, .deferred);
        self.api = try @import("native/api.zig").shareCreated(owned_api orelse return error.ApiCreationFailed);
        const api = self.api.object.?;
        library.function(.material_registry)(&self.materials, api);
        library.function(.print_settings_api)(&self.settings_api, api);
        library.function(.print_settings_registry)(&self.settings_registry, api);
        if (self.materials.object == null or self.settings_api.object == null or self.settings_registry.object == null)
            return error.NativeRegistryCreationFailed;
    }

    fn createScene(self: *Services, plugin: *const Shared) !void {
        const library = self.library;
        var scene_plugin = plugin.clone(library);
        defer scene_plugin.release(library);
        var scene_api = self.settings_api.clone(library);
        defer scene_api.release(library);
        var scene_registry = self.settings_registry.clone(library);
        defer scene_registry.release(library);
        var preferences: native.PrinterPreferences = .{};
        const scene = try abi.allocateNative(registry.objects.scene_manager.size);
        library.function(.construct_scene_manager)(scene, &scene_plugin, &scene_api, &scene_registry, .default, &preferences, true, null);
        self.scene_manager = try Shared.fromQObject(scene);

        var project_scene = self.scene_manager.clone(library);
        defer project_scene.release(library);
        const project = try abi.allocateNative(registry.objects.project_info.size);
        library.function(.construct_project_info)(project, &project_scene, null);
        self.project_info = try Shared.fromQObject(project);

        const bounds = try self.printerBounds();
        const camera = try abi.allocateNative(registry.objects.camera_manager.size);
        library.function(.construct_camera_manager)(camera, &bounds);
        self.camera_manager = try Shared.fromQObject(camera);
        if (!abi.preform_register_camera_animation(camera, library.function(.interpolate_camera_pose)))
            return error.CameraAnimationRegistrationFailed;
    }

    fn connectCamera(self: *Services) !void {
        try self.refreshCamera();
        if (!relay.onPropertyChange(self.project_info.object.?, "scene", self.camera_manager.object.?, self, "CameraManager", refreshCamera))
            return error.CameraSceneConnectionFailed;
    }

    fn createSceneTools(self: *Services) !void {
        const library = self.library;
        if (abi.preform_register_meta_type(library.pointer(*const anyopaque, registry.objects.auto_layout.meta_type)) <= 0)
            return error.LayoutKnobsRegistrationFailed;
        self.layout_factory = try Shared.fromMetaType(library, registry.objects.layout_factory, "PreForm::AutoLayout::AutoLayoutTaskFactory");
        self.model_edit_factory = try Shared.fromMetaType(library, registry.objects.model_edit_factory, "PreForm::ModelEditUtils::ModelEditUtilsTaskFactory");
        self.auto_orient_factory = try Shared.fromMetaType(library, registry.objects.auto_orient_factory, "PreForm::AutoOrient::AutoOrientTaskFactory");
        self.cage_factory = try Shared.fromMetaType(library, registry.objects.cage_factory, "PreForm::PartCage::PartCageTaskFactory");
        self.scene_factory = try Shared.fromMetaType(library, registry.objects.scene_factory, "PreForm::Core::SceneFactory");
        self.duplicate_factory = try Shared.fromMetaType(library, registry.objects.duplicate_factory, "PreForm::Core::DuplicateTaskFactory");
        self.cage_controller = try Shared.fromMetaType(library, registry.objects.cage_controller, "PreForm::PartCage::PartCageController");
        try self.updateCageScene();
        try self.updateCageKnobs();
        if (!relay.onPropertyChange(self.project_info.object.?, "scene", self.cage_controller.object.?, self, "part_cage", updateCageScene) or
            !relay.onPropertyChange(self.project_info.object.?, "activeKnobs", self.cage_controller.object.?, self, "part_cage", updateCageKnobs))
            return error.CageInputConnectionFailed;
    }

    fn updateCageScene(self: *const Services) !void {
        try cage.updateScene(self.library, self.cage_controller.object.?, self.project_info.object.?);
    }

    fn updateCageKnobs(self: *const Services) !void {
        try cage.updateKnobs(self.library, self.cage_controller.object.?, self.project_info.object.?);
    }

    fn registerQml(self: *const Services) !void {
        inline for (.{
            .{ "Common", "BuildOS", "build_os" },
            .{ "LibPreForm.Native", "SceneManager", "scene_manager" },
            .{ "LibPreForm.Native", "ProjectInfo", "project_info" },
            .{ "LibPreForm.Native", "CameraManager", "camera_manager" },
            .{ "LibPreForm.Native", "PartCageController", "cage_controller" },
            .{ "PartCage", "TaskFactory", "cage_factory" },
            .{ "AutoLayout", "AutoLayoutTaskFactory", "layout_factory" },
            .{ "ModelEditUtils", "ModelEditUtilsTaskFactory", "model_edit_factory" },
            .{ "AutoOrient", "AutoOrientTaskFactory", "auto_orient_factory" },
            .{ "Core.Scene", "SceneFactory", "scene_factory" },
            .{ "Core.Scene", "DuplicateTaskFactory", "duplicate_factory" },
            .{ "MaterialRegistry", "Registry", "materials" },
            .{ "PrintSettings", "Registry", "settings_registry" },
            .{ "PrintSettings", "Api", "settings_api" },
            .{ "PrintSettings", "API", "settings_api" },
            .{ "DashboardConnectionManager", "DashboardConnectionManager", "dashboard" },
        }) |entry| {
            if (abi.preform_register_native_singleton(entry[0], entry[1], @field(self, entry[2]).object.?, null) < 0)
                return error.NativeServicesRegistrationFailed;
        }
    }

    fn refreshCamera(self: *const Services) !void {
        const bounds = try self.printerBounds();
        self.library.function(.set_camera_bounds)(self.camera_manager.object.?, bounds);
    }

    fn printerBounds(self: *const Services) !native.Bounds {
        const qml_scene = abi.preform_object_property(self.project_info.object.?, "scene") orelse return error.MissingActiveScene;
        return self.library.printerBoundingBox(native.coreScene(qml_scene));
    }

    fn release(self: *Services) void {
        // Destroy signal receivers before the objects they observe.
        inline for (.{ "duplicate_factory", "scene_factory", "auto_orient_factory", "model_edit_factory", "cage_controller", "cage_factory", "layout_factory", "camera_manager", "project_info", "scene_manager", "settings_registry", "settings_api", "materials", "api", "logger", "dashboard", "build_os" }) |field|
            @field(self, field).release(self.library);
    }
};
