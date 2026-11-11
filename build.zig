const std = @import("std");
const PackageFormat = enum { unbundled, appimage, flatpak };
const UpdateBackend = enum { disabled, appimage };

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const package_format = try packagingOption(b, PackageFormat, "package-format", "PREFORM_PACKAGE_FORMAT", .unbundled);
    const update_backend = try packagingOption(b, UpdateBackend, "update-backend", "PREFORM_UPDATE_BACKEND", if (package_format == .appimage) .appimage else .disabled);
    if (package_format == .flatpak and update_backend != .disabled)
        return error.FlatpakSelfUpdatesMustBeDisabled;
    const version = b.option([]const u8, "version", "Community desktop version") orelse
        b.graph.environ_map.get("PREFORM_VERSION") orelse "0.1.0";
    _ = try std.SemanticVersion.parse(version);
    const options = b.addOptions();
    options.addOption(PackageFormat, "package_format", package_format);
    options.addOption(UpdateBackend, "update_backend", update_backend);
    options.addOption([]const u8, "version", version);
    options.addOption([]const u8, "release_repository", b.option([]const u8, "release-repository", "GitHub repository for community releases") orelse
        b.graph.environ_map.get("PREFORM_RELEASE_REPOSITORY") orelse "ToxicPine/preform-linux");
    options.addOption([]const u8, "appimage_update_tool", b.graph.environ_map.get("PREFORM_APPIMAGE_UPDATE_TOOL") orelse "appimageupdatetool");
    const bindings_path = b.option([]const u8, "qt-source", "Pinned libqt6zig source directory") orelse
        b.graph.environ_map.get("LIBQT6ZIG_SOURCE") orelse return error.MissingQtSource;
    const bindings: std.Build.LazyPath = .{ .cwd_relative = bindings_path };
    const registry_path = b.option([]const u8, "registry", "Generated native registry from the pinned server input") orelse
        b.graph.environ_map.get("PREFORM_REGISTRY") orelse return error.MissingNativeRegistry;
    const registry_directory = std.Io.Dir.path.dirname(registry_path) orelse ".";
    // QML type registrations change the Zig registry without changing SDK
    // offsets. Each generated C++ header gets its own content-derived include
    // directory, so unrelated registry edits keep the C++ build cache.
    var generated: std.EnumArray(Generated, std.Build.LazyPath) = undefined;
    for (std.enums.values(Generated)) |header| {
        const files = b.addWriteFiles();
        const name = b.fmt("{s}.hpp", .{@tagName(header)});
        _ = files.add(name, try std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.fmt("{s}/{s}", .{ registry_directory, name }), b.allocator, .limited(1024 * 1024)));
        generated.set(header, files.getDirectory());
    }
    const cxx = b.option([]const u8, "cxx", "C++ compiler matching the target Qt ABI") orelse
        b.graph.environ_map.get("CXX") orelse "g++";
    const sentry_prefix = b.option([]const u8, "sentry-prefix", "Pinned sentry-native installation") orelse
        b.graph.environ_map.get("SENTRY_PREFIX") orelse return error.MissingSentrySdk;
    const cflags = try pkgConfig(b, &.{ "--cflags", "Qt6Widgets", "Qt6Qml", "Qt6OpenGL", "Qt6WebEngineQuick", "Qt6DBus", "gl" });
    const tc = b.addTranslateC(.{
        .root_source_file = bindings.path(b, "include/libqt6c.h"),
        .target = target,
        .optimize = optimize,
    });
    const c = tc.createModule();
    const types = b.createModule(.{ .root_source_file = bindings.path(b, "include/libqtc.zig") });
    types.addImport("qt6c", c);
    const qt = b.createModule(.{
        .root_source_file = bindings.path(b, "include/libqt6.zig"),
        .target = target,
        .optimize = optimize,
    });
    qt.addImport("qt6c", c);
    qt.addImport("qt6zig", types);
    qt.addImport("libqt6", qt);
    const module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addImport("libqt6zig", qt);
    module.addOptions("build_options", options);
    const reporting = b.createModule(.{
        .root_source_file = b.path("src/crash/sentry.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    reporting.addIncludePath(.{ .cwd_relative = b.fmt("{s}/include", .{sentry_prefix}) });
    reporting.addLibraryPath(.{ .cwd_relative = b.fmt("{s}/lib", .{sentry_prefix}) });
    reporting.addRPath(.{ .cwd_relative = b.fmt("{s}/lib", .{sentry_prefix}) });
    reporting.linkSystemLibrary("sentry", .{ .use_pkg_config = .no });
    module.addImport("crash_reporting", reporting);
    const registry_module = b.createModule(.{
        .root_source_file = .{ .cwd_relative = registry_path },
        .target = target,
        .optimize = optimize,
    });
    module.addImport("server_registry", registry_module);
    // Zig probes compile against a copy of src/ with their entry point at its
    // root, so each probe is one module that may import any source file.
    const probes = [_]Probe{
        .{ .case = "flatpak_relaunch", .name = "flatpak-relaunch-test", .steps = &.{
            .{ .name = "test-flatpak-relaunch", .description = "Verify the Flatpak launcher's restart request, its arguments and failures on a private session bus" },
        } },
        .{ .case = "manufacturing_task", .name = "manufacturing-task-test", .all_bridges = true, .steps = &.{
            .{ .name = "test-manufacturing-task", .description = "Verify native manufacturing tasks, real FORM preparation, futures and cancellation against local fixtures (requires resources, SDK and server)" },
        } },
        .{ .case = "manufacturing_scene", .name = "manufacturing-scene-test", .all_bridges = true, .steps = &.{
            .{ .name = "test-manufacturing-scene", .description = "Verify native manufacturing scene metrics, schema and snapshot ownership (requires resources, vendor library and server)" },
        } },
        .{ .case = "manufacturing_quote", .name = "manufacturing-quote-test", .steps = &.{
            .{ .name = "test-manufacturing-quote", .description = "Verify original manufacturing quote reply conversions and ownership (no SDK or display required)" },
        } },
        .{ .case = "manufacturing_backend", .name = "manufacturing-backend-test", .bridges = &.{"qt/abi"}, .steps = &.{
            .{ .name = "test-manufacturing-backend", .description = "Verify manufacturing HTTP requests, cancellation and failures against a local backend (no SDK or display required)" },
        } },
        .{ .case = "manufacturing_upload", .name = "manufacturing-upload-test", .bridges = &.{"qt/abi"}, .steps = &.{
            .{ .name = "test-manufacturing-upload", .description = "Verify full manufacturing upload/checkout HTTP, streaming and cancellation against local fixtures (no SDK or display required)" },
        } },
        .{ .case = "collection_upload", .name = "collection-upload-test", .bridges = &.{"qt/abi"}, .steps = &.{
            .{ .name = "test-collection-upload", .description = "Verify collection requests, signed multipart uploads, failures and cancellation against local fixtures (no SDK or display required)" },
        } },
        .{ .case = "manufacturing_result", .name = "manufacturing-result-test", .bridges = &.{ "qt/abi", "manufacturing/upload_result" }, .steps = &.{
            .{ .name = "test-manufacturing-result", .description = "Verify native manufacturing URL futures, completion notifications and ownership (requires resources and vendor library)" },
        } },
        .{ .case = "http_project", .name = "http-project-test", .all_bridges = true, .fixture = true, .steps = &.{
            .{ .name = "test-http-project", .description = "Verify native REST edits use the desktop project and undo history (requires resources and vendor library)" },
        } },
        .{ .case = "editor_source_tabs", .name = "editor-source-tabs-test", .bridges = &.{"print_settings/editor/source_tab"}, .steps = &.{
            .{ .name = "test-editor-source-tabs", .description = "Verify immutable editor tabs and QML value lifetimes (no SDK or display required)" },
        } },
        .{ .case = "preset_edit", .name = "preset-edit-test", .steps = &.{
            .{ .name = "test-preset-edit", .description = "Verify dental preset document edits and snapshot preservation (no SDK or display required)" },
            .{ .name = "test-preset-edit-sdk", .description = "Verify edited preset resolution, support application, and registry persistence (requires resources and vendor library)", .application = true },
        } },
        .{ .case = "preset_model_data", .name = "preset-model-data-test", .bridges = &.{"presets/model_data"}, .steps = &.{
            .{ .name = "test-preset-model-data", .description = "Verify queued model metadata, typed sequences, and QML value lifetimes (no SDK or display required)" },
        } },
        .{ .case = "project_data", .name = "project-data-test", .bridges = &.{"project/data"}, .fixture = true, .steps = &.{
            .{ .name = "test-project-data", .description = "Verify original bindable project-row data contracts and QML lifetimes (requires vendor library and desktop contracts)" },
        } },
        .{ .case = "page_state", .name = "page-state-test", .bridges = &.{ "qt/abi", "dashboard/page_state" }, .fixture = true, .steps = &.{
            .{ .name = "test-page-state", .description = "Verify original navigation, native OAuth handoff and account ownership (requires vendor library and desktop contracts)" },
        } },
    };
    var probe_modules: [probes.len]*std.Build.Module = undefined;
    for (probes, &probe_modules) |probe, *probe_module| {
        const files = b.addWriteFiles();
        _ = files.addCopyDirectory(b.path("src"), "", .{ .include_extensions = &.{".zig"} });
        // Embedded test data sits beside the copied entry point.
        _ = files.addCopyDirectory(b.path(b.fmt("tests/{s}", .{probe.case})), "", .{ .exclude_extensions = &.{ ".zig", ".py", ".cpp", ".pyc" } });
        probe_module.* = b.createModule(.{
            .root_source_file = files.addCopyFile(b.path(b.fmt("tests/{s}/main.zig", .{probe.case})), "probe.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        probe_module.*.addImport("libqt6zig", qt);
        probe_module.*.addImport("server_registry", registry_module);
        probe_module.*.addImport("crash_reporting", reporting);
    }
    const preset_store_module = b.createModule(.{
        .root_source_file = b.path("src/presets/store.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    preset_store_module.addImport("libqt6zig", qt);
    const store_bindings = [_][]const u8{
        "src/libqfile.cpp",
        "src/libqfiledevice.cpp",
        "src/libqiodevice.cpp",
        "src/libqsavefile.cpp",
        "src/libquuid.cpp",
        "src/libqtemporarydir.cpp",
        "src/libqjsondocument.cpp",
        "src/libqjsonarray.cpp",
        "src/libqjsonobject.cpp",
        "src/libqjsonvalue.cpp",
        "src/libqvariant.cpp",
        "src/libqnumeric.cpp",
        "src/libqfileinfo.cpp",
        "src/libqdir.cpp",
    };
    const sources = [_][]const u8{
        "src/libqstring.cpp",
        "src/libqbytearray.cpp",
        "src/libqcoreapplication.cpp",
        "src/libqapplication.cpp",
        "src/libqguiapplication.cpp",
        "src/libqclipboard.cpp",
        "src/libqmimedata.cpp",
        "src/libqmatrix4x4.cpp",
        "src/libqvectornd.cpp",
        "src/libqquaternion.cpp",
        "src/libqsocketnotifier.cpp",
        "src/libqdesktopservices.cpp",
        "src/libqkeysequence.cpp",
        "src/libqresource.cpp",
        "src/libqregularexpression.cpp",
        "src/libqtimer.cpp",
        "src/libqthread.cpp",
        "src/libqeventloop.cpp",
        "src/libqcoreevent.cpp",
        "src/libqevent.cpp",
        "src/libqdiriterator.cpp",
        "src/libqobject.cpp",
        "src/libqproperty.cpp",
        "src/libqabstractitemmodel.cpp",
        "src/libqabstractproxymodel.cpp",
        "src/libqsortfilterproxymodel.cpp",
        "src/libqobjectdefs.cpp",
        "src/libqmetaobject.cpp",
        "src/libqmetatype.cpp",
        "src/libqlocale.cpp",
        "src/libqfilesystemwatcher.cpp",
        "src/libqprocess.cpp",
        "src/libqdatetime.cpp",
        "src/libqurl.cpp",
        "src/libqurlquery.cpp",
        "src/libqsettings.cpp",
        "src/libqtranslator.cpp",
        "src/libqsysinfo.cpp",
        "src/libqstandardpaths.cpp",
        "src/libqwindow.cpp",
        "src/libqscreen.cpp",
        "src/libqrect.cpp",
        "src/libqsize.cpp",
        "src/libqimage.cpp",
        "src/libqcolor.cpp",
        "src/libqpainter.cpp",
        "src/libqopenglcontext.cpp",
        "src/libqoffscreensurface.cpp",
        "src/libqsurfaceformat.cpp",
        "src/opengl/libqopenglversionprofile.cpp",
        "src/opengl/libqopenglversionfunctions.cpp",
        "src/opengl/libqopenglversionfunctionsfactory.cpp",
        "src/qml/libqjsvalue.cpp",
        "src/qml/libqjsengine.cpp",
        "src/extras-qtprivate/libqmetaobjectbuilder_p.cpp",
        "src/qml/libqqmlapplicationengine.cpp",
        "src/qml/libqqmlengine.cpp",
        "src/qml/libqqmlcontext.cpp",
        "src/qml/libqqmlcomponent.cpp",
        "src/qml/libqqml.cpp",
        "src/quick/libqquickwindow.cpp",
        "src/quick/libqquickitem.cpp",
        "src/quick/libqquickpainteditem.cpp",
        "src/svg/libqsvgrenderer.cpp",
        "src/webengine/libqtwebenginequickglobal.cpp",
        "src/webengine/libqquickwebengineprofile.cpp",
        "src/webengine/libqwebenginecookiestore.cpp",
        "src/webengine/libqwebengineurlschemehandler.cpp",
        "src/webengine/libqwebengineurlscheme.cpp",
        "src/network/libqnetworkcookie.cpp",
        "src/network/libqnetworkaccessmanager.cpp",
        "src/network/libqnetworkrequest.cpp",
        "src/network/libqnetworkreply.cpp",
        "src/network/libqhttpmultipart.cpp",
        "src/network/libqsslconfiguration.cpp",
        "src/network/libqtcpserver.cpp",
        "src/posix-extras-dbus/libqdbusconnection.cpp",
        "src/posix-extras-dbus/libqdbusmessage.cpp",
        "src/posix-extras-dbus/libqdbusargument.cpp",
    };
    const cpp_args: []const []const u8 = &.{ cxx, "-std=c++17", "-O2", "-fPIC", "-ffunction-sections", "-fdata-sections", "-DQT_NO_VERSION_TAGGING", "-c" };
    const includes = try pkgConfig(b, &.{ "--variable=includedir", "Qt6Core" });
    const moc_path = b.option([]const u8, "moc", "Host Qt meta-object compiler") orelse
        b.graph.environ_map.get("PREFORM_MOC") orelse path: {
        const dirs = try pkgConfig(b, &.{ "--variable=libexecdir", "Qt6Core" });
        break :path b.fmt("{s}/moc", .{dirs[0]});
    };
    const qt_private: []const []const u8 = &.{
        b.fmt("-I{s}/QtCore/6.11.1", .{includes[0]}),
        b.fmt("-I{s}/QtCore/6.11.1/QtCore", .{includes[0]}),
    };
    for (sources ++ store_bindings) |source| {
        const compile = b.addSystemCommand(cpp_args);
        compile.addArgs(cflags);
        if (std.mem.eql(u8, source, "src/svg/libqsvgrenderer.cpp"))
            compile.addArgs(try pkgConfig(b, &.{ "--cflags", "Qt6Svg" }));
        if (std.mem.indexOf(u8, source, "extras-qtprivate") != null) {
            compile.addArgs(qt_private);
            compile.addArg(b.fmt("-I{s}/QtCore/6.11.1/QtCore/private", .{includes[0]}));
        }
        const stem = source[0 .. source.len - ".cpp".len];
        const inputs = try bindingFiles(b, bindings_path, &.{
            source,
            b.fmt("{s}.h", .{stem}),
            b.fmt("{s}.hxx", .{stem}),
            "src/qtlibc.h",
        });
        compile.addFileArg(inputs.path(b, source));
        compile.addArg("-o");
        const object = compile.addOutputFileArg(b.fmt("{s}.o", .{std.Io.Dir.path.stem(source)}));
        module.addObjectFile(object);
        for (probe_modules) |probe_module| probe_module.addObjectFile(object);
        for (store_bindings) |binding| {
            if (std.mem.eql(u8, binding, source)) {
                preset_store_module.addObjectFile(object);
                break;
            }
        }
    }
    const native: Native = .{
        .b = b,
        .args = cpp_args,
        .cflags = cflags,
        .moc = moc_path,
        .qt_private = qt_private,
        .generated = generated,
        // qt/abi.cpp subclasses libqt6zig's virtual wrappers.
        .bindings = (try bindingFiles(b, bindings_path, &.{
            "src/libqobject.hxx",
            "src/libqabstractitemmodel.hxx",
            "src/libqsortfilterproxymodel.hxx",
            "src/quick/libqquickpainteditem.hxx",
            "src/qtlibc.h",
        })).path(b, "src"),
    };
    // Every C++ bridge sits beside its Zig consumer and is part of the application.
    var bridge_names: std.ArrayList([]const u8) = .empty;
    {
        var source_dir = try std.Io.Dir.cwd().openDir(b.graph.io, b.pathFromRoot("src"), .{ .iterate = true });
        defer source_dir.close(b.graph.io);
        var walker = try source_dir.walk(b.allocator);
        defer walker.deinit();
        while (try walker.next(b.graph.io)) |entry| {
            if (entry.kind == .file and std.mem.endsWith(u8, entry.path, ".cpp"))
                try bridge_names.append(b.allocator, b.dupe(entry.path[0 .. entry.path.len - ".cpp".len]));
        }
    }
    std.mem.sort([]const u8, bridge_names.items, {}, lessThan);
    var bridges: std.StringArrayHashMapUnmanaged(std.Build.LazyPath) = .empty;
    for (bridge_names.items) |name| try bridges.put(b.allocator, name, try native.object(b.fmt("src/{s}.cpp", .{name})));
    for (bridges.values()) |object| module.addObjectFile(object);
    for (probes, probe_modules) |probe, probe_module| {
        if (probe.all_bridges) {
            for (bridges.values()) |object| probe_module.addObjectFile(object);
        } else for (probe.bridges) |name| probe_module.addObjectFile(bridges.get(name) orelse return error.UnknownBridge);
        if (probe.fixture) probe_module.addObjectFile(try native.object(b.fmt("tests/{s}/fixture.cpp", .{probe.case})));
    }
    for ([_][]const u8{ "Qt6Concurrent", "Qt6Core", "Qt6Gui", "Qt6Widgets", "Qt6Qml", "Qt6Network", "Qt6DBus", "Qt6OpenGL", "Qt6Quick", "Qt6WebEngineQuick", "Qt6WebEngineCore", "Qt6Svg" }) |lib| {
        module.linkSystemLibrary(lib, .{});
        for (probe_modules) |probe_module| probe_module.linkSystemLibrary(lib, .{});
    }
    module.linkSystemLibrary("spnav", .{});
    // Link the C++ runtime matching the bridge compiler, not Zig's libc++.
    for ([_][]const u8{ "libstdc++.so.6", "libgcc_s.so.1" }) |runtime| {
        const library = (try commandWords(b, &.{ cxx, b.fmt("--print-file-name={s}", .{runtime}) }))[0];
        const directory: std.Build.LazyPath = .{ .cwd_relative = std.Io.Dir.path.dirname(library).? };
        for ([_]*std.Build.Module{ module, preset_store_module } ++ probe_modules) |consumer| {
            consumer.addObjectFile(.{ .cwd_relative = library });
            consumer.addRPath(directory);
        }
    }
    preset_store_module.linkSystemLibrary("Qt6Core", .{});
    const core_dirs = try pkgConfig(b, &.{ "--variable=libdir", "Qt6Core" });
    preset_store_module.addRPath(.{ .cwd_relative = core_dirs[0] });
    const preset_store_test = b.addTest(.{ .root_module = preset_store_module });
    const preset_store_run = if (b.option([]const u8, "test-interpreter", "ELF interpreter for native build-time tests")) |interpreter| run: {
        const step = b.addSystemCommand(&.{interpreter});
        step.addArtifactArg(preset_store_test);
        step.enableTestRunnerMode();
        break :run step;
    } else b.addRunArtifact(preset_store_test);
    b.step("test-preset-store", "Verify custom-preset file persistence and failed-write handling").dependOn(&preset_store_run.step);
    for ([_][]const u8{ "Qt6Core", "Qt6Qml", "Qt6WebEngineQuick" }) |lib| {
        const dirs = try pkgConfig(b, &.{ "--variable=libdir", lib });
        module.addRPath(.{ .cwd_relative = dirs[0] });
        for (probe_modules) |probe_module| probe_module.addRPath(.{ .cwd_relative = dirs[0] });
    }
    const exe = b.addExecutable(.{ .name = "preform-linux", .root_module = module });
    exe.setLinkerScript(b.path("src/native/tls.ld"));
    b.installArtifact(exe);
    for (probes, probe_modules) |probe, probe_module| {
        if (!probe.all_bridges) probe_module.addObjectFile(bridges.get("native/tls").?);
        const executable = b.addExecutable(.{ .name = probe.name, .root_module = probe_module });
        executable.setLinkerScript(b.path("src/native/tls.ld"));
        for (probe.steps) |step| {
            const check = b.addSystemCommand(&.{ "python", "-m", b.fmt("tests.{s}", .{probe.case}), "--binary" });
            check.addArtifactArg(executable);
            if (step.application) {
                check.addArg("--qml-binary");
                check.addArtifactArg(exe);
            }
            if (b.args) |args| check.addArgs(args);
            b.step(step.name, step.description).dependOn(&check.step);
        }
    }
    const crash_module = b.createModule(.{
        .root_source_file = b.path("tests/crash_reporting/probe.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    crash_module.addImport("crash_reporting", reporting);
    const crash_probe = b.addExecutable(.{ .name = "crash-probe", .root_module = crash_module });
    const crash_test = b.addSystemCommand(&.{ "python", "-m", "tests.crash_reporting", "--binary" });
    crash_test.addArtifactArg(crash_probe);
    crash_test.addArg("--qml-binary");
    crash_test.addArtifactArg(exe);
    crash_test.addArg("--rcc");
    const qt_libexec = try pkgConfig(b, &.{ "--variable=libexecdir", "Qt6Core" });
    crash_test.addArg(b.fmt("{s}/rcc", .{qt_libexec[0]}));
    b.step("test-crash-reporting", "Verify consent gating, local delivery, and native crash minidumps").dependOn(&crash_test.step);
    const run = b.addRunArtifact(exe);
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run the recovered PreForm interface").dependOn(&run.step);
    // QML cases, run against the application by tests.support.qml.
    inline for (.{
        .{ "native", "test", false, "Verify native singleton properties and change signals (requires resources and vendor library)" },
        .{ "product_settings", "test-product-settings", false, "Verify native release settings and original reactive window titles (requires resources and vendor library)" },
        .{ "consumable_enums", "test-consumable-enums", false, "Verify native consumable enum values and original editor notification states (requires resources and vendor library)" },
        .{ "qml_lifecycle", "test-qml-lifecycle", false, "Verify QML properties and destruction callbacks on Zig objects (requires resources)" },
        .{ "signal_waiter", "test-signal-waiter", false, "Verify modal signal waits, nesting and destruction (requires resources)" },
        .{ "parenting", "test-parenting", false, "Verify dialog QObject ownership separately from visual parenting (requires resources)" },
        .{ "file_formats", "test-file-formats", false, "Verify native format filters, metadata, and URL classification (requires resources and vendor library)" },
        .{ "json_validator", "test-json-validator", true, "Validate shipped presets and nested schema failures through the SDK (requires resources and vendor library)" },
        .{ "print_setting_resolver", "test-print-setting-resolver", true, "Verify preset objects, native profile selection, and support overrides (requires resources and vendor library)" },
        .{ "project_history", "test-project-history", false, "Verify native command ownership, undo, redo, branching, and one-off edits (requires resources and vendor library)" },
        .{ "render", "test-render", false, "Verify native rendering and camera animation (requires resources, vendor library, and OpenGL)" },
        .{ "page_state", "test-page-state-qml", false, "Verify page enums, singleton bindings and requests through QML (requires resources and vendor library)" },
        .{ "print_time", "test-print-time", false, "Verify native background estimates and desktop tracker state (requires resources and vendor library)" },
        .{ "print_time_display", "test-print-time-display", false, "Verify Zig tracker properties, signals, and input lifetimes (requires resources)" },
        .{ "project_tracker", "test-project-tracker", false, "Verify saved-state comparisons and project tracking (requires resources and vendor library)" },
    }) |case| {
        const check = qmlTest(b, exe, case[0]);
        // These cases read shipped preset files through XMLHttpRequest.
        if (case[2]) check.setEnvironmentVariable("QML_XHR_ALLOW_FILE_READ", "1");
        b.step(case[1], case[3]).dependOn(&check.step);
    }
    // Python cases driving the application, optionally with a native QML
    // fixture plugin built from tests/<case>/fixture.cpp.
    const app_cases = [_]AppCase{
        .{ .case = "desktop", .step = "test-desktop", .description = "Verify the original Wayland window and CAD import through its native server" },
        .{ .case = "native_tls", .step = "test-native-tls", .description = "Verify SDK thread-local storage cannot overlap the executable's own TLS (requires vendor library)" },
        .{ .case = "editor_catalog", .step = "test-editor-catalog", .description = "Verify native editor sources, profile updates and snapshot lifetimes (requires resources and vendor library)" },
        .{ .case = "editor_session", .step = "test-editor-session", .description = "Verify editor selection, weak lifetimes and owned native snapshots (requires resources and vendor library)" },
        .{ .case = "editor_mutations", .step = "test-editor-mutations", .description = "Verify source-specific editor saves and persisted native erasure (requires resources and vendor library)" },
        .{ .case = "editor_erasure", .step = "test-editor-erasure", .description = "Verify editor erasure state and native pending-profile replacement (requires resources and vendor library)" },
        .{ .case = "editor_bulk_erasure", .step = "test-editor-bulk-erasure", .description = "Verify source-aware bulk erasure and native partial failures (requires resources and vendor library)" },
        .{ .case = "editor_import", .step = "test-editor-import", .description = "Verify native FPS import diagnostics, caching and persistence (requires resources and vendor library)" },
        .{ .case = "editor_conflicts", .step = "test-editor-conflicts", .fixture = "NativeEditorConflictFixture", .description = "Verify native FPS conflict classifications and typed dialog values (requires resources and vendor library)" },
        .{ .case = "editor_files", .step = "test-editor-files", .fixture = "NativeEditorFilesFixture", .description = "Verify native source-folder actions and independent FPS export snapshots (requires resources and vendor library)" },
        .{ .case = "editor_algorithms", .step = "test-editor-algorithms", .description = "Verify native algorithm mutation, editor state and restart persistence (requires resources and vendor library)" },
        .{ .case = "editor_controller", .step = "test-editor-controller", .fixture = "NativeEditorControllerFixture", .description = "Verify the original controller contract, native operations and structured diagnostics (requires resources and vendor library)" },
        .{ .case = "editor_proxy", .step = "test-editor-proxy", .fixture = "NativeEditorProxyFixture", .description = "Verify native editor filtering, ordering, identity lookup and Qt delegates (requires resources and vendor library)" },
        .{ .case = "editor_filters", .step = "test-editor-filters", .fixture = "NativeEditorFiltersFixture", .description = "Verify original filter choices, native snapshots, counts and session controls (requires resources and vendor library)" },
        .{ .case = "editor_fields", .step = "test-editor-fields", .fixture = "NativeEditorFieldsFixture", .description = "Verify native field editing, filtering, tables and undo/redo (requires resources and vendor library)" },
        .{ .case = "editor_preferences", .step = "test-editor-preferences", .fixture = "NativeEditorPreferencesFixture", .description = "Verify editor preferences, persistence and the original field grid (requires resources and vendor library)" },
        .{ .case = "editor_list_model", .step = "test-editor-list-model", .description = "Verify editor rows, source selection, native updates and Qt delegates (requires resources and vendor library)" },
        .{ .case = "editor_list_model", .step = "test-editor-row", .args = &.{"--row"}, .description = "Verify the original editor row and its actions (requires resources and vendor library)" },
        .{ .case = "resin_droplet", .step = "test-resin-droplet", .description = "Compare rendered droplets with upstream SVG assets (requires resources, vendor library and OpenGL)" },
        .{ .case = "dashboard_profile", .step = "test-dashboard-profile", .fixture = "NativeDashboardFixture", .libraries = &.{ "Qt6Network", "Qt6WebEngineCore", "Qt6WebEngineQuick" }, .description = "Verify Dashboard profile persistence, native account cookies and lifetimes (requires resources and vendor library)" },
        .{ .case = "spaceball", .step = "test-spaceball", .fixture = "NativeSpaceballFixture", .libraries = &.{"Qt6Network"}, .description = "Verify spacenav input, native motion transforms and absent-driver startup (requires resources and vendor library)" },
        .{ .case = "scan_to_model", .step = "test-scan-to-model", .fixture = "NativeScanToModelFixture", .description = "Verify scan parameters, native trim/extrusion and persisted preferences (requires resources, vendor library and server)" },
        .{ .case = "auto_orient", .step = "test-auto-orient", .fixture = "NativeAutoOrientFixture", .description = "Verify native mesh orientation, result ownership and Qt contracts (requires resources, vendor library and server)" },
        .{ .case = "part_frame", .step = "test-part-frame", .fixture = "NativeFrameFixture", .bridges = &.{"project/snapshot"}, .description = "Verify native frame geometry, ownership, cancellation and desktop Qt contracts (requires resources, vendor library and server)" },
        .{ .case = "support_tracker", .step = "test-support-tracker", .fixture = "NativeSupportTrackerFixture", .description = "Verify support snapshots, per-volume overrides and desktop Qt contracts (requires resources, vendor library and server)" },
        .{ .case = "deferred_init", .step = "test-deferred-init", .fixture = "NativeDeferredInitFixture", .description = "Verify background material startup and print-cache retention (requires resources and vendor library)" },
        .{ .case = "preset_contract", .step = "test-preset-contract", .fixture = "NativePresetContractFixture", .description = "Verify original preset contracts, typed sequences and card UI (requires resources and vendor library)" },
        .{ .case = "job_setup_preset_selection", .step = "test-job-setup-preset-selection", .fixture = "NativePresetSelectionFixture", .description = "Verify preset selection identity, snapshots and original dental controls (requires resources and vendor library)" },
        .{ .case = "job_setup_preset_step", .step = "test-job-setup-preset-step", .fixture = "NativePresetStepFixture", .description = "Verify custom-preset step contracts, animated UI and weak ownership (requires resources and vendor library)" },
        .{ .case = "job_setup_template_printers", .step = "test-job-setup-template-printers", .fixture = "NativeTemplatePrintersFixture", .description = "Verify fixed dental printer rows and original Qt inheritance (requires resources and vendor library)" },
        .{ .case = "job_setup_template_step", .step = "test-job-setup-template-step", .fixture = "NativeTemplateStepFixture", .description = "Verify native template filtering, original view, signals and lifetimes (requires resources and vendor library)" },
        .{ .case = "job_setup_orientation", .step = "test-job-setup-orientation", .fixture = "NativeOrientationFixture", .description = "Verify orientation contracts, category choices and original controls (requires resources and vendor library)" },
        .{ .case = "job_setup_supports", .step = "test-job-setup-supports", .fixture = "NativeSupportsFixture", .description = "Verify support defaults, native snapshots and original controls (requires resources and vendor library)" },
        .{ .case = "dental_preset_banner", .step = "test-dental-preset-banner", .fixture = "NativeBannerFixture", .description = "Verify dental banner metadata, dismissal persistence and original controls (requires resources and vendor library)" },
        .{ .case = "job_setup_controller_contract", .step = "test-job-setup-controller-contract", .fixture = "NativeControllerContractFixture", .description = "Verify the generic controller contract before dental inheritance (requires resources and vendor library)" },
        .{ .case = "dental_job_setup_controller", .step = "test-dental-job-setup-controller", .fixture = "NativeDentalControllerFixture", .description = "Verify dental controller contracts, create/edit/reentry and the original workflow (requires resources and vendor library)" },
        .{ .case = "apply_preset_controller", .step = "test-apply-preset-controller", .fixture = "NativeApplyPresetFixture", .description = "Verify preset picker metadata, queued files, preselection and the original modal (requires resources and vendor library)" },
        .{ .case = "models_list", .step = "test-models-list", .fixture = "NativeModelsListFixture", .bridges = &.{"project/snapshot"}, .description = "Verify native model-list rows, groups, labels, editing state and weak lifetimes (requires resources and vendor library)" },
        .{ .case = "shallow_tree_model", .step = "test-shallow-tree-model", .fixture = "NativeTreeModelFixture", .description = "Verify original tree inheritance, UUID expansion, typed properties and lifetime (requires resources and vendor library)" },
        .{ .case = "print_history", .step = "test-print-history", .fixture = "NativeHistoryFixture", .description = "Verify Dashboard history, original gadget contracts, filtering, voting and header controls (requires resources and vendor library)" },
        .{ .case = "collision", .step = "test-collision", .fixture = "NativeCollisionFixture", .description = "Verify native collisions, task cancellation, future lifetimes and original Qt contracts (requires resources and vendor library)" },
        .{ .case = "onboarding", .step = "test-onboarding", .fixture = "NativeOnboardingFixture", .description = "Verify original tour contracts, navigation, page snapshots and rendered onboarding (requires resources and vendor library)" },
        .{ .case = "translation", .step = "test-translation", .fixture = "NativeTranslationFixture", .description = "Verify native translation, snapshots, history and original controls (requires resources and vendor library)" },
        .{ .case = "part_cage", .step = "test-part-cage", .fixture = "NativeCageFixture", .description = "Verify live native cage inputs, task execution, history and original controls (requires resources and vendor library)" },
        .{ .case = "unit_labels", .step = "test-unit-labels", .fixture = "NativeUnitLabelsFixture", .description = "Verify original unit metadata, constants and translation context (requires resources and vendor library)" },
        .{ .case = "material_ui", .step = "test-material-ui", .fixture = "NativeMaterialUiFixture", .description = "Verify desktop material labels, descriptions, icons, eligibility and Qt contract (requires resources and vendor library)" },
        .{ .case = "manufacturing_manager", .step = "test-manufacturing-manager", .fixture = "NativeManufacturingFixture", .description = "Verify original manufacturing manager metadata, quote policy, login, native ordering and original dialog against local fixtures (requires resources, SDK and server)" },
        .{ .case = "ui_preferences", .step = "test-ui-preferences", .fixture = "NativeUiPreferencesFixture", .description = "Verify original desktop preference contracts, defaults, notifications and persistence (requires resources and vendor library)" },
        .{ .case = "print_generation", .step = "test-print-generation", .fixture = "NativePrintGenerationFixture", .description = "Verify real Form 4 print files, preview, factory contract and cancellation (requires resources, SDK, server and OpenGL)" },
        .{ .case = "print_flow", .step = "test-print-flow", .fixture = "NativePrintFlowFixture", .description = "Verify the original Form 4 print state with collection consent, rejection and network failures (requires resources, SDK, server and OpenGL)" },
        .{ .case = "collection_task", .step = "test-collection-task", .fixture = "NativeCollectionFixture", .description = "Verify model consent, real FORM collection, snapshots, native cancellation and shutdown (requires resources, SDK and server)" },
        .{ .case = "support_controller", .step = "test-support-controller", .fixture = "NativeSupportControllerFixture", .bridges = &.{"support/controller"}, .description = "Verify support clipboard, selection, recall identity and contact-location reuse (requires resources and vendor library)" },
        .{ .case = "support_profile", .step = "test-support-profile", .fixture = "NativeSupportProfileFixture", .bridges = &.{"support/profile"}, .description = "Verify native FAS round trips, density/size dependencies, and malformed-profile rejection (requires resources and vendor library)" },
        .{ .case = "support_profiles", .step = "test-support-profiles", .fixture = "NativeSupportProfilesFixture", .description = "Verify saved FAS profiles, atomic persistence, selection snapshots and original Qt contracts (requires resources and vendor library)" },
        .{ .case = "auto_layout", .step = "test-auto-layout", .fixture = "NativeLayoutFixture", .description = "Verify layout options, material defaults, original controls and native SLA/SLS task results (requires resources and vendor library)" },
        .{ .case = "viewport_cache", .step = "test-viewport-cache", .fixture = "NativeViewportCacheFixture", .description = "Verify native viewport cache data, scene updates, enums and rendered output (requires resources and vendor library)" },
        .{ .case = "build_os", .step = "test-build-os", .fixture = "NativeBuildOSFixture", .description = "Verify original platform singleton metadata and native Linux values (requires resources and vendor library)" },
        .{ .case = "external_urls", .step = "test-external-urls", .fixture = "NativeUrlsFixture", .description = "Verify all original URLs, typed dispatch, browser PKCE and native feedback identities (requires resources and vendor library)" },
        .{ .case = "auto_save", .step = "test-auto-save", .fixture = "NativeAutoSaveFixture", .description = "Verify deferred autosave, recovery files, quit cleanup and original Qt contracts (requires resources and vendor library)" },
        .{ .case = "recent_files", .step = "test-recent-files", .fixture = "NativeRecentFilesFixture", .description = "Verify recent-file ordering, encoded persistence and original menu integration (requires resources and vendor library)" },
        .{ .case = "whats_new", .step = "test-whats-new", .fixture = "NativeAnnouncementFixture", .description = "Verify announcement migration, dismissal, persistence and original Qt contract (requires resources)" },
        .{ .case = "application_closer", .step = "test-application-closer", .fixture = "NativeApplicationCloserFixture", .description = "Verify original close contract, canceled quits and restart requests (requires resources and vendor library)" },
        .{ .case = "project_commands", .step = "test-project-commands", .fixture = "NativeProjectCommandsFixture", .bridges = &.{"project/commands"}, .description = "Verify native desktop mutation forwards, selection, transforms and history (requires resources and vendor library)" },
        .{ .case = "shortcut_translator", .step = "test-shortcut-translator", .fixture = "NativeShortcutFixture", .description = "Verify native shortcut bindings, plus keys, translations and original Qt contracts (requires resources and vendor library)" },
        .{ .case = "view_preferences", .step = "test-view-preferences", .fixture = "NativeViewPreferencesFixture", .description = "Verify view toggles, signal ordering, persistence and original Qt contracts (requires resources and vendor library)" },
        .{ .case = "file_open", .step = "test-file-open", .fixture = "NativeFileOpenFixture", .description = "Verify native file events, URL queues, login callbacks and desktop launch arguments (requires resources and vendor library)" },
        .{ .case = "project_snapshot", .step = "test-project-snapshot", .fixture = "NativeProjectSnapshotFixture", .bridges = &.{"project/snapshot"}, .description = "Verify per-volume scene snapshots, native printer capabilities and owning lifetimes (requires resources and vendor library)" },
        .{ .case = "project_model", .step = "test-project-model", .fixture = "NativeProjectModelFixture", .description = "Verify hierarchical project indexes, stable row data and incremental native updates (requires resources and vendor library)" },
        .{ .case = "project_volume_menu", .step = "test-project-volume-menu", .fixture = "NativeVolumeMenuFixture", .description = "Verify original volume-menu contracts, native updates and signal ordering (requires resources and vendor library)" },
        .{ .case = "file_dialog_registry", .step = "test-file-dialog-registry", .fixture = "NativeFileDialogFixture", .description = "Verify dialog folder metadata, URL handling and settings migration (requires resources and vendor library)" },
        .{ .case = "preset_registry", .step = "test-preset-registry", .description = "Verify preset catalog, working snapshots, and persistent custom presets (requires resources and vendor library)" },
        .{ .case = "project_load", .step = "test-project-load", .description = "Verify native FORM loading, undoable imports, and errors (requires resources and vendor library)" },
        .{ .case = "import_stl_state", .step = "test-import-stl-state", .description = "Verify native mesh import phases, file batches, cancellation and undo (requires resources and vendor library)" },
        .{ .case = "import_behavior", .step = "test-import-behavior", .description = "Verify recovered import priorities, mode combinations and late configuration (requires resources and vendor library)" },
        .{ .case = "import_contract", .step = "test-import-contract", .fixture = "NativeImportContractFixture", .description = "Verify the exact desktop mesh-import Qt contract (requires resources and vendor library)" },
        .{ .case = "import_scan", .step = "test-import-scan", .fixture = "NativeScanImportFixture", .description = "Verify original scan import, repair bypass, error filtering and undo (requires resources and vendor library)" },
        .{ .case = "import_partial", .step = "test-import-partial", .fixture = "NativePartialImportFixture", .description = "Verify valid-subset import, original error dialogs, reload isolation and undo (requires resources, vendor library and supported FORM)" },
        .{ .case = "import_reload", .step = "test-import-reload", .fixture = "NativeReloadFixture", .description = "Verify private reload scenes, support replacement and one undoable command (requires resources, vendor library and supported FORM)" },
        .{ .case = "import_stl_ui", .step = "test-import-stl-ui", .description = "Verify the original mesh-import state machine and project adoption (requires resources and vendor library)" },
        .{ .case = "import_cad", .step = "test-import-cad", .fixture = "NativeCadFixture", .description = "Verify real CAD tessellation, native tasks and original import UI (requires resources, vendor library and CAD runtime)" },
        .{ .case = "import_multibody", .step = "test-import-multibody", .fixture = "NativeMultiBodyFixture", .description = "Verify multi-body metadata, original dialog choices, placement, cancellation and undo (requires resources, vendor library and CAD runtime)" },
        .{ .case = "file_watcher", .step = "test-file-watcher", .description = "Verify source tracking across writes, atomic saves, and reloads (requires resources)" },
        .{ .case = "window_registry", .step = "test-window-registry", .description = "Verify window persistence across restarts and changed screen bounds (requires resources)" },
        .{ .case = "project_save", .step = "test-project-save", .description = "Verify real project saving and FORM recognition (requires resources and vendor library)" },
        .{ .case = "save_controller", .step = "test-save-controller", .fixture = "NativeSaveFixture", .description = "Verify deferred native thumbnails, save snapshots, cancellation and original save state (requires resources, SDK, server and OpenGL)" },
        .{ .case = "thumbnails", .step = "test-thumbnails", .description = "Verify native preview images (requires resources, vendor library, and OpenGL)" },
    };
    var fixtures: std.StringHashMapUnmanaged(std.Build.LazyPath) = .empty;
    for (app_cases) |case| {
        const check = b.addSystemCommand(&.{ "python", "-m", b.fmt("tests.{s}", .{case.case}), "--binary" });
        check.addArtifactArg(exe);
        if (case.fixture) |uri| {
            const fixture = try nativeQmlFixture(native, bridges, .{ .source = b.fmt("tests/{s}/fixture.cpp", .{case.case}), .uri = uri, .bridges = case.bridges, .libraries = case.libraries });
            try fixtures.put(b.allocator, case.case, fixture);
            check.addArg("--fixture-root");
            check.addDirectoryArg(fixture);
        }
        check.addArgs(case.args);
        if (std.mem.eql(u8, case.case, "file_open")) {
            check.addArg("--rcc");
            check.addArg(b.graph.environ_map.get("PREFORM_RCC") orelse b.fmt("{s}/rcc", .{qt_libexec[0]}));
        }
        if (std.mem.eql(u8, case.case, "project_model")) {
            check.addArg("--editor-fixture-root");
            check.addDirectoryArg(fixtures.get("models_list") orelse return error.MissingMeshEditorFixture);
        }
        if (b.args) |args| check.addArgs(args);
        b.step(case.step, case.description).dependOn(&check.step);
    }
    // The project-load suite also exercises most of these through its rendering branch.
    // Keep a direct entry point so job-setup changes need no FORM round trip.
    const job_setup_test = b.step("test-job-setup", "Verify native job-setup models and original panels (requires resources and vendor library)");
    const queue_fixture = try nativeQmlFixture(native, bridges, .{
        .source = "tests/job_setup_fleet_device_info/fixture.cpp",
        .uri = "NativeQueueFixture",
    });
    var previous_job_setup: ?*std.Build.Step = null;
    for ([_][]const u8{ "job_setup_native", "job_setup_controller", "job_setup_fleet_device_info", "native_camera", "job_setup_device_info_data", "job_setup_core_device_info", "job_setup_empty_device_info", "job_setup_fleet_data", "job_setup_fleet_categories", "job_setup_factory", "job_setup_section", "job_setup_state", "job_setup_material_selection", "job_setup_material_step", "job_setup_printer_types", "job_setup_printer_step", "add_printer", "job_setup_choices", "job_setup_step", "job_setup_print_settings", "job_setup_print_options", "job_setup_print_step" }) |case| {
        const check = b.addSystemCommand(&.{ "python", "-m", b.fmt("tests.{s}", .{case}), "--binary" });
        check.addArtifactArg(exe);
        if (std.mem.eql(u8, case, "job_setup_native"))
            b.step("test-job-setup-native", "Verify native scene snapshots, registry lookup and support comparisons (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_controller"))
            b.step("test-job-setup-controller", "Verify the original controller and complete native modal (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_fleet_device_info")) {
            check.addArg("--fixture-root");
            check.addDirectoryArg(queue_fixture);
            b.step("test-live-fleet", "Verify live SDK queues, the original group panel, and retained lifetimes (requires resources and vendor library)").dependOn(&check.step);
        }
        if (b.args) |args| check.addArgs(args);
        if (std.mem.eql(u8, case, "native_camera"))
            b.step("test-native-camera", "Verify native snapshot/video views and QML lifetime (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_device_info_data"))
            b.step("test-device-info-data", "Verify native printer identities, firmware and parent-group snapshots (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_core_device_info"))
            b.step("test-core-device-info", "Verify native printer details and the original information panel (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_empty_device_info"))
            // Keep the standalone empty-model check usable without the SDK.
            b.step("test-empty-device-info", "Verify the empty model and lifetime (original panel requires vendor library)").dependOn(&qmlTest(b, exe, case).step);
        if (std.mem.eql(u8, case, "job_setup_fleet_data"))
            b.step("test-fleet-data", "Verify native fleet-member lookup and material descriptions (requires resources and vendor library)").dependOn(&check.step);
        if (std.mem.eql(u8, case, "job_setup_fleet_categories"))
            b.step("test-fleet-categories", "Verify native fleet grouping and the original group panel (requires resources and vendor library)").dependOn(&check.step);
        // These suites launch their own SDK processes; avoid oversubscribing
        // native geometry/renderer workers when running the aggregate.
        if (previous_job_setup) |previous| check.step.dependOn(previous);
        previous_job_setup = &check.step;
    }
    job_setup_test.dependOn(previous_job_setup.?);
    const state_test = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/print_time/state.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.step("test-print-time-state", "Verify print-time invalidation and stale-result handling").dependOn(&b.addRunArtifact(state_test).step);
    const material_cost_test = b.addSystemCommand(&.{ "python", "-m", "tests.material_cost", "--zig", b.graph.zig_exe });
    b.step("test-material-cost", "Verify recovered price storage and SLA units").dependOn(&material_cost_test.step);
    const relaunch_test = b.addSystemCommand(&.{ "python", "-m", "tests.relaunch", "--zig", b.graph.zig_exe });
    b.step("test-relaunch", "Verify restart completion: launcher statuses and the successor that waits for exit (host build, no Qt)").dependOn(&relaunch_test.step);
    const consent_test = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/consent/state.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.step("test-consent-state", "Verify consent defaults, independent choices, and version changes").dependOn(&b.addRunArtifact(consent_test).step);
    const consent_settings_test = b.addSystemCommand(&.{ "python", "-m", "tests.consent", "--binary" });
    consent_settings_test.addArtifactArg(exe);
    if (b.args) |args| consent_settings_test.addArgs(args);
    b.step("test-consent", "Verify consent properties and persistence across restarts (requires resources and vendor library)").dependOn(&consent_settings_test.step);
    const web_test = qmlTest(b, exe, "webengine");
    b.step("test-webengine", "Verify embedded Chromium loading and JavaScript (requires resources)").dependOn(&web_test.step);
}

/// Cache each wrapper by its C++ contents, independently of Zig-only binding
/// patches. A changed Nix source path otherwise recompiles every Qt wrapper.
fn bindingFiles(b: *std.Build, root: []const u8, paths: []const []const u8) !std.Build.LazyPath {
    const files = b.addWriteFiles();
    for (paths) |path| {
        const content = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.fmt("{s}/{s}", .{ root, path }), b.allocator, .limited(4 * 1024 * 1024)) catch |err| {
            // Value types have no generated virtual-subclass header.
            if (err == error.FileNotFound and std.mem.endsWith(u8, path, ".hxx")) continue;
            return err;
        };
        _ = files.add(path, content);
    }
    return files.getDirectory();
}

fn nativeQmlFixture(native: Native, bridges: std.StringArrayHashMapUnmanaged(std.Build.LazyPath), fixture: struct {
    source: []const u8,
    /// The plugin library is named after the lowercase URI.
    uri: []const u8,
    /// src/ bridges linked into the plugin.
    bridges: []const []const u8 = &.{},
    libraries: []const []const u8 = &.{},
}) !std.Build.LazyPath {
    const b = native.b;
    const plugin_name = try std.ascii.allocLowerString(b.allocator, fixture.uri);
    const link = b.addSystemCommand(&.{ native.args[0], "-shared" });
    link.addFileArg(try native.object(fixture.source));
    for (fixture.bridges) |name| link.addFileArg(bridges.get(name) orelse return error.UnknownBridge);
    link.addArgs(try pkgConfig(b, &.{ "--libs", "Qt6Core", "Qt6Gui", "Qt6Qml" }));
    for (fixture.libraries) |library| link.addArgs(try pkgConfig(b, &.{ "--libs", library }));
    link.addArgs(&.{ "-ldl", "-o" });
    const plugin = b.addWriteFiles();
    _ = plugin.add(b.fmt("{s}/qmldir", .{fixture.uri}), b.fmt("module {s}\nplugin {s}\n", .{ fixture.uri, plugin_name }));
    _ = plugin.addCopyFile(link.addOutputFileArg(b.fmt("lib{s}.so", .{plugin_name})), b.fmt("{s}/lib{s}.so", .{ fixture.uri, plugin_name }));
    return plugin.getDirectory();
}

fn mocSource(b: *std.Build, moc_path: []const u8, cflags: []const []const u8, path: []const u8, headers: []const []const u8) std.Build.LazyPath {
    const moc = b.addSystemCommand(&.{moc_path});
    moc.addArgs(cflags);
    for (headers) |header| moc.addFileInput(b.path(header));
    moc.addFileArg(b.path(path));
    moc.addArg("-o");
    const files = b.addWriteFiles();
    const name = b.fmt("{s}.moc", .{std.Io.Dir.path.stem(path)});
    _ = files.addCopyFile(moc.addOutputFileArg(name), name);
    return files.addCopyFile(b.path(path), std.Io.Dir.path.basename(path));
}

fn qmlTest(b: *std.Build, exe: *std.Build.Step.Compile, case: []const u8) *std.Build.Step.Run {
    const run = b.addSystemCommand(&.{ "python", "-m", "tests.support.qml", "--binary" });
    run.addArtifactArg(exe);
    run.addArg("--qml");
    run.addFileArg(b.path(b.fmt("tests/{s}/main.qml", .{case})));
    if (b.args) |args| run.addArgs(args);
    return run;
}

fn packagingOption(b: *std.Build, comptime T: type, name: []const u8, environment: []const u8, default: T) !T {
    if (b.option(T, name, "Package/update integration policy")) |value| return value;
    if (b.graph.environ_map.get(environment)) |text|
        return std.meta.stringToEnum(T, text) orelse error.InvalidPackagingOption;
    return default;
}

fn pkgConfig(b: *std.Build, arguments: []const []const u8) ![]const []const u8 {
    const argv = try b.allocator.alloc([]const u8, arguments.len + 1);
    argv[0] = b.graph.environ_map.get("PKG_CONFIG") orelse "pkg-config";
    @memcpy(argv[1..], arguments);
    return commandWords(b, argv);
}

fn commandWords(b: *std.Build, argv: []const []const u8) ![]const []const u8 {
    const result = try std.process.run(b.allocator, b.graph.io, .{ .argv = argv });
    if (result.term != .exited or result.term.exited != 0) {
        std.log.err("{s}", .{result.stderr});
        return error.BuildToolFailed;
    }
    var words: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, result.stdout, " \t\r\n");
    while (it.next()) |word| try words.append(b.allocator, word);
    return words.toOwnedSlice(b.allocator);
}

const Generated = enum { server_registry, project_commands, support_profiles, support_controller, viewport, sdk_tls, http, manufacturing };

const AppCase = struct {
    case: []const u8,
    step: []const u8,
    description: []const u8,
    /// QML URI of the case's native fixture plugin.
    fixture: ?[]const u8 = null,
    /// src/ bridges linked into the fixture to exercise their real native paths.
    bridges: []const []const u8 = &.{},
    libraries: []const []const u8 = &.{},
    args: []const []const u8 = &.{},
};

const Probe = struct {
    case: []const u8,
    name: []const u8,
    /// src/ bridges whose objects the probe links.
    bridges: []const []const u8 = &.{},
    /// A probe exercising Services needs the same native bridges as the app.
    all_bridges: bool = false,
    /// Link tests/<case>/fixture.cpp.
    fixture: bool = false,
    steps: []const struct {
        name: []const u8,
        description: []const u8,
        /// The case also drives the application binary.
        application: bool = false,
    },
};

/// Compiles project C++ (bridges and test fixtures). Each source declares its
/// own inputs through its includes: quoted project headers are src-rooted
/// (fixtures may also use tests/support), generated SDK headers name their
/// registry file, `<stem>.moc` requests MOC, Qt private includes request Qt's
/// private headers, and libqt6zig `.hxx` headers request the binding headers.
const Native = struct {
    b: *std.Build,
    args: []const []const u8,
    cflags: []const []const u8,
    moc: []const u8,
    qt_private: []const []const u8,
    generated: std.EnumArray(Generated, std.Build.LazyPath),
    bindings: std.Build.LazyPath,

    const Inputs = struct {
        headers: std.ArrayList([]const u8) = .empty,
        generated: std.EnumSet(Generated) = .initEmpty(),
        moc: bool = false,
        qt_private: bool = false,
        bindings: bool = false,
    };

    fn object(self: Native, source: []const u8) !std.Build.LazyPath {
        const b = self.b;
        var inputs: Inputs = .{};
        try scan(b, source, source, &inputs);
        var flags: std.ArrayList([]const u8) = .empty;
        try flags.appendSlice(b.allocator, self.cflags);
        // Absolute paths plus explicit file inputs: unrelated source edits
        // must not invalidate every C++ object.
        try flags.append(b.allocator, b.fmt("-I{s}", .{b.pathFromRoot("src")}));
        if (std.mem.startsWith(u8, source, "tests/")) try flags.append(b.allocator, b.fmt("-I{s}", .{b.pathFromRoot("tests/support")}));
        if (inputs.qt_private) try flags.appendSlice(b.allocator, self.qt_private);
        const compile = b.addSystemCommand(self.args);
        compile.addArgs(&.{ "-Wall", "-Wextra", "-Werror" });
        compile.addArgs(flags.items);
        var generated = inputs.generated.iterator();
        while (generated.next()) |header| compile.addPrefixedDirectoryArg("-I", self.generated.get(header));
        if (inputs.bindings) compile.addPrefixedDirectoryArg("-isystem", self.bindings);
        for (inputs.headers.items) |header| compile.addFileInput(b.path(header));
        compile.addFileArg(if (inputs.moc) mocSource(b, self.moc, flags.items, source, inputs.headers.items) else b.path(source));
        compile.addArg("-o");
        const name = try b.allocator.dupe(u8, source[0 .. source.len - ".cpp".len]);
        std.mem.replaceScalar(u8, name, '/', '_');
        return compile.addOutputFileArg(b.fmt("{s}.o", .{name}));
    }

    fn scan(b: *std.Build, root: []const u8, path: []const u8, inputs: *Inputs) !void {
        const text = try std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.pathFromRoot(path), b.allocator, .limited(4 * 1024 * 1024));
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "#include <")) {
                if (std.mem.indexOf(u8, line, "private/") != null) inputs.qt_private = true;
                if (std.mem.endsWith(u8, line, ".hxx>")) inputs.bindings = true;
                continue;
            }
            if (!std.mem.startsWith(u8, line, "#include \"")) continue;
            const name = line["#include \"".len .. std.mem.lastIndexOfScalar(u8, line, '"') orelse return error.MalformedInclude];
            if (std.mem.endsWith(u8, name, ".moc")) {
                if (path.ptr != root.ptr or !std.mem.eql(u8, std.Io.Dir.path.stem(name), std.Io.Dir.path.stem(root))) return error.ForeignMocInclude;
                inputs.moc = true;
                continue;
            }
            if (generatedHeader(name)) |header| {
                inputs.generated.insert(header);
                continue;
            }
            const header = try resolve(b, path, name) orelse {
                std.log.err("{s}: unresolved include \"{s}\"", .{ path, name });
                return error.UnresolvedInclude;
            };
            const known = for (inputs.headers.items) |item| {
                if (std.mem.eql(u8, item, header)) break true;
            } else false;
            if (!known) {
                try inputs.headers.append(b.allocator, header);
                try scan(b, root, header, inputs);
            }
        }
    }

    fn generatedHeader(name: []const u8) ?Generated {
        for (std.enums.values(Generated)) |header| {
            if (std.mem.endsWith(u8, name, ".hpp") and std.mem.eql(u8, name[0 .. name.len - ".hpp".len], @tagName(header))) return header;
        }
        return null;
    }

    /// Quoted includes resolve beside the including file, then src/; test
    /// sources may also use tests/support/.
    fn resolve(b: *std.Build, from: []const u8, name: []const u8) !?[]const u8 {
        const directories = [_][]const u8{ std.Io.Dir.path.dirname(from) orelse ".", "src", "tests/support" };
        for (directories[0..if (std.mem.startsWith(u8, from, "tests/")) 3 else 2]) |directory| {
            const candidate = try std.Io.Dir.path.resolve(b.allocator, &.{ directory, name });
            std.Io.Dir.cwd().access(b.graph.io, b.pathFromRoot(candidate), .{}) catch continue;
            return candidate;
        }
        return null;
    }
};

fn lessThan(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}
