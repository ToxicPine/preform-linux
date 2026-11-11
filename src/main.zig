const std = @import("std");
const qt = @import("libqt6zig");
const abi = @import("qt/abi.zig");
const Vendor = @import("native/vendor.zig").Vendor;
const Services = @import("services.zig").Services;
const relaunch = @import("app/relaunch.zig");

pub fn main(init: std.process.Init) !u8 {
    if (relaunch.awaitPredecessor(init)) |exit_status| return exit_status;
    try abi.installDiagnostics();
    if (@import("build_options").package_format == .flatpak) {
        if (try @import("app/flatpak_restart.zig").runForLauncher(init)) |exit_status| return exit_status;
    }
    const exit_status = try runDesktop(init);
    // The desktop has released everything a restarted one will use.
    return relaunch.completeAfterExit(init, exit_status);
}

fn runDesktop(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    // Upstream's framebuffer renderer requires OpenGL. WebEngine must prepare
    // its shared contexts before QApplication creates the platform integration.
    qt.QQuickWindow.setGraphicsApi(qt.qsgrendererinterface_enums.GraphicsApi.OpenGL);
    @import("dashboard/profile.zig").initialize();
    qt.QtWebEngineQuick.initialize();
    const app = qt.QApplication.new(allocator, &argc, args);
    defer app.delete();
    const desktop_locale = qt.QLocale.new();
    defer desktop_locale.delete();
    defer @import("crash_reporting").shutdown();
    qt.QGuiApplication.setDesktopFileName("org.preformlinux.PreForm");
    qt.QCoreApplication.setApplicationName("Morpfer");
    qt.QGuiApplication.setApplicationDisplayName("Morpfer");
    qt.QCoreApplication.setOrganizationName("Morpfer");
    qt.QCoreApplication.setApplicationVersion(@import("build_options").version);
    var quit_after_ms: ?i32 = null;
    var vendor_path: ?[]const u8 = null;
    var resource_file: ?[]const u8 = null;
    var entry: []const u8 = "qrc:/qml/MainWindowLoader.qml";
    const application_args = qt.QCoreApplication.arguments(allocator);
    var files: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i < application_args.len) : (i += 1) {
        if (std.mem.eql(u8, application_args[i], "--resources") and i + 1 < application_args.len) {
            i += 1;
            resource_file = application_args[i];
        } else if (std.mem.eql(u8, application_args[i], "--vendor-library") and i + 1 < application_args.len) {
            i += 1;
            vendor_path = application_args[i];
        } else if (std.mem.eql(u8, application_args[i], "--quit-after-ms") and i + 1 < application_args.len) {
            i += 1;
            const milliseconds = try std.fmt.parseInt(i32, application_args[i], 10);
            if (milliseconds <= 0) return error.InvalidQuitInterval;
            quit_after_ms = milliseconds;
        } else if (std.mem.eql(u8, application_args[i], "--qml") and i + 1 < application_args.len) {
            i += 1;
            entry = application_args[i];
        } else if (std.mem.eql(u8, application_args[i], "--")) {
            try files.appendSlice(allocator, application_args[i + 1 ..]);
            break;
        } else if (!std.mem.startsWith(u8, application_args[i], "-")) {
            try files.append(allocator, application_args[i]);
        }
    }
    if (resource_file) |path| {
        if (!abi.preform_configure_qml_cache(try allocator.dupeZ(u8, path)))
            return error.QmlCacheConfigurationFailed;
        if (!qt.QResource.registerResource(path)) return error.ResourceRegistrationFailed;
    } else {
        std.log.err("Pass --resources with the recovered upstream .rcc archive", .{});
        return error.MissingResources;
    }
    const language_settings = try @import("app/language_settings.zig").createSingleton();
    defer language_settings.delete();
    try @import("app/signal_waiter.zig").register();
    try @import("import/file_watcher.zig").FileWatcher.register();
    try @import("app/updater.zig").Updater.register();
    try @import("print_time/tracker.zig").Tracker.register();
    try @import("app/window_registry.zig").WindowRegistry.register();
    try @import("project/tasks.zig").ProjectTasks.register();
    try @import("project/loader.zig").Loader.register();
    try @import("import/model_loader.zig").Loader.register();
    try @import("project/load_controller.zig").Controller.register();
    try @import("import/form_state.zig").State.register();
    try @import("project/tracker.zig").Tracker.register();
    try @import("consent/settings.zig").Settings.register();
    try @import("crash/reporter.zig").Reporter.register();
    try @import("import/file_formats.zig").register();
    try @import("native/json_validator.zig").Validator.register();
    try @import("print_settings/resolver.zig").Resolver.register();
    try @import("print_settings/editor/catalog.zig").register();
    try @import("job_setup/choices.zig").register();
    try @import("app/ui_preferences.zig").register();
    try @import("app/file_dialogs.zig").register();
    try @import("onboarding/controller.zig").register();
    try @import("printers/firmware.zig").register();
    try @import("support/tasks.zig").register();
    try @import("app/scoped_logger.zig").register();
    try @import("materials/cost_registry.zig").register();
    try @import("materials/cost_model.zig").register();
    try @import("reports/job_statistics.zig").register();
    try @import("support/place.zig").register();
    @import("crash/reporter.zig").restoreConsent();
    var vendor: ?Vendor = null;
    defer if (vendor) |*value| value.deinit();
    var services: ?*Services = null;
    defer if (services) |value| value.destroy(allocator);
    var spaceball: ?qt.QObject = null;
    defer if (spaceball) |value| value.delete();
    var api_handle: ?qt.QObject = null;
    defer if (api_handle) |value| value.delete();
    var preset_registry: ?qt.QObject = null;
    defer if (preset_registry) |value| value.delete();
    var command_history: ?qt.QObject = null;
    defer if (command_history) |value| value.delete();
    var project_commands: ?qt.QObject = null;
    defer if (project_commands) |value| value.delete();
    var filter_session: ?qt.QObject = null;
    defer if (filter_session) |value| value.delete();
    var editor_preferences: ?qt.QObject = null;
    defer if (editor_preferences) |value| value.delete();
    var support_tracker: ?qt.QObject = null;
    defer if (support_tracker) |value| value.delete();
    var support_controller: ?qt.QObject = null;
    defer if (support_controller) |value| value.delete();
    var support_profiles: ?qt.QObject = null;
    defer if (support_profiles) |value| value.delete();
    var layout_options: ?qt.QObject = null;
    defer if (layout_options) |value| value.delete();
    var embedded_http_server: ?qt.QObject = null;
    defer if (embedded_http_server) |value| value.delete();
    var collection_manager: ?qt.QObject = null;
    defer if (collection_manager) |value| value.delete();
    if (vendor_path) |path| {
        vendor = try Vendor.open(init, path);
        try vendor.?.registerTypes();
        services = try Services.create(allocator, vendor.?.library, &vendor.?.plugin_manager);
        try @import("project/save_controller.zig").registerNativeTypes();
        spaceball = try @import("app/spaceball.zig").create();
        try @import("native/api.zig").register();
        api_handle = try @import("native/api.zig").createSingleton(vendor.?.library, &services.?.api);
        collection_manager = try @import("collection/manager.zig").createSingleton();
        try @import("presets/preset.zig").register();
        try @import("presets/registry.zig").register();
        // The server SDK selects en_US during initialization. Preserve the
        // desktop's locale for UI formatting after backend services are ready.
        qt.QLocale.setDefault(desktop_locale);
        preset_registry = try @import("presets/registry.zig").createSingleton();
        command_history = try @import("project/history.zig").createSingleton();
        embedded_http_server = try @import("http/server.zig").createSingleton(vendor.?.library, &services.?.api, .{ .ptr = @ptrCast(services.?.project_info.object.?) }, .{ .ptr = @ptrCast(services.?.scene_manager.object.?) }, command_history.?);
        project_commands = try @import("project/commands.zig").createSingleton();
    }
    try @import("import/stl_state.zig").State.register();
    try @import("project/save_controller.zig").Controller.register();
    const external_urls = try @import("app/urls.zig").createSingleton(if (vendor) |value| value.library else null);
    defer external_urls.delete();
    // Job-setup properties include SDK value containers. Resolve their types
    // after native registration, before Qt builds the QML property caches.
    try @import("job_setup/step_factory.zig").register();
    // Typed scene properties need the SDK descriptors before metadata is built.
    try @import("reports/model_statistics.zig").register();
    try @import("models_list/model.zig").register();
    try @import("scene/translate.zig").register();
    try @import("collision/factory.zig").register();
    try @import("print_history/model.zig").register();
    try @import("dashboard/profile.zig").register();
    if (services != null) {
        try @import("project/volume_menu.zig").register();
        inline for (@import("server_registry").namespaces) |namespace| {
            if (comptime std.mem.eql(u8, namespace.name, "ModelLocking")) {
                const core = qt.QMetaObject{ .ptr = @ptrCast(@constCast(services.?.library.pointer(*const anyopaque, namespace.meta_object))) };
                try @import("project/data.zig").register(core);
            }
        }
        try @import("project/model.zig").register();
        try @import("print_settings/editor/list_model.zig").register();
        try @import("print_settings/editor/proxy_model.zig").register();
        try @import("print_settings/editor/combo_models.zig").register();
        try @import("print_settings/editor/session.zig").register();
        filter_session = try @import("print_settings/editor/filter_session.zig").createSingleton();
        editor_preferences = try @import("print_settings/editor/preferences.zig").createSingleton();
    }
    try @import("materials/resin_droplet.zig").register();
    try @import("materials/ui_helpers.zig").register();
    const material_ui = try @import("materials/ui_helpers.zig").createSingleton();
    defer material_ui.delete();
    const unit_labels = try @import("app/unit_labels.zig").createSingleton();
    defer unit_labels.delete();
    const shortcuts = try @import("app/shortcuts.zig").createSingleton();
    defer shortcuts.delete();
    const view_preferences = try @import("app/view_preferences.zig").createSingleton();
    defer view_preferences.delete();
    const file_open = try @import("app/file_open.zig").createSingleton();
    defer file_open.delete();
    const recent_files = try @import("app/recent_files.zig").createSingleton();
    defer recent_files.delete();
    const parenting = try @import("app/parenting.zig").createSingleton();
    defer parenting.delete();
    const application_lifecycle = try @import("app/lifecycle.zig").createSingleton();
    defer application_lifecycle.delete();
    const taskbar = try @import("app/taskbar.zig").createSingleton();
    defer taskbar.delete();
    const application_closer = try @import("app/closer.zig").createSingleton();
    defer application_closer.delete();
    if (services != null) {
        support_tracker = try @import("support/tracker.zig").createSingleton();
        support_controller = try @import("support/controller.zig").createSingleton(support_tracker.?);
        support_profiles = try @import("support/profiles_controller.zig").createSingleton(support_tracker.?);
        layout_options = try @import("layout/tracker.zig").createSingleton();
    }
    const scan_registry = try @import("scan_to_model/registry.zig").createSingleton();
    defer scan_registry.delete();
    try @import("printers/add_printer.zig").register();
    const ui_preferences = try @import("app/ui_preferences.zig").createSingleton();
    defer ui_preferences.delete();
    const auto_save_factory = try @import("app/auto_save.zig").createSingleton(ui_preferences);
    defer auto_save_factory.delete();
    const announcements = try @import("app/whats_new.zig").createSingleton();
    defer announcements.delete();
    const manufacturing_manager = if (services != null) try @import("manufacturing/manager.zig").createSingleton() else null;
    defer if (manufacturing_manager) |value| value.delete();
    const cache_controller_factory = try @import("viewport/controller.zig").createSingleton();
    defer cache_controller_factory.delete();
    const page_state = if (services) |value| try @import("dashboard/page_state.zig").createSingleton(&.{ .library = value.library, .manager = value.dashboard }, file_open) else null;
    defer if (page_state) |value| value.delete();
    if (std.mem.eql(u8, entry, "qrc:/qml/MainWindowLoader.qml") and files.items.len != 0) {
        const working_directory = try std.Io.Dir.cwd().realPathFileAlloc(init.io, ".", allocator);
        for (files.items) |file| {
            const url = qt.QUrl.fromUserInput3(file, working_directory, qt.qurl_enums.UserInputResolutionOption.AssumeLocalFile);
            defer url.delete();
            try @import("app/file_open.zig").add(file_open, url);
        }
    }
    const file_dialog_registry = try @import("app/file_dialogs.zig").createSingleton();
    defer file_dialog_registry.delete();
    const shared_tasks = try @import("printers/firmware.zig").createSingleton();
    defer shared_tasks.delete();
    const support_tasks = try @import("support/tasks.zig").createSingleton();
    defer support_tasks.delete();
    const collisions = try @import("collision/factory.zig").createSingleton();
    defer collisions.delete();
    const frame_factory = if (services != null) try @import("part_frame/factory.zig").createSingleton() else null;
    defer if (frame_factory) |value| value.delete();
    const engine = qt.QQmlApplicationEngine.new();
    defer engine.delete();
    engine.addImportPath("qrc:/qt/qml");
    engine.addImportPath("qrc:/modules");
    qt.qqml_h.qmlRegisterModule("UI", 1, 1);
    engine.onObjectCreationFailed(onFailed);
    engine.onQuit(onQuit);
    engine.onExit(onExit);
    engine.load2(entry);
    const roots = engine.rootObjects(init.gpa);
    defer init.gpa.free(roots);
    if (roots.len == 0) return error.QmlCreationFailed;
    std.log.debug("QML root loaded: {s}", .{entry});
    const quit_timer = qt.QTimer.new();
    defer quit_timer.delete();
    if (quit_after_ms) |milliseconds| {
        quit_timer.setSingleShot(true);
        quit_timer.onTimeout(onTimeout);
        quit_timer.start(milliseconds);
    }
    const exit_code = qt.QGuiApplication.exec();
    // Finish in-flight saves while everything they notify is still alive.
    @import("project/writer.zig").awaitAll();
    if (@import("app/updater.zig").isRelaunchPending()) relaunch.request();
    // A process exit status keeps the low eight bits of Qt's exit code.
    return @truncate(@as(u32, @bitCast(exit_code)));
}

fn onFailed(_: qt.QQmlApplicationEngine, _: qt.QUrl) callconv(.c) void {
    std.log.err("Upstream QML contract is unresolved; see the preceding Qt diagnostics", .{});
    qt.QCoreApplication.exit1(1);
}
fn onQuit(_: qt.QQmlApplicationEngine) callconv(.c) void {
    qt.QGuiApplication.quit();
}

fn onExit(_: qt.QQmlApplicationEngine, code: i32) callconv(.c) void {
    qt.QCoreApplication.exit1(code);
}

fn onTimeout(_: qt.QTimer) callconv(.c) void {
    qt.QCoreApplication.quit();
}
