const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("qt/object.zig");
const Vendor = @import("native/vendor.zig").Vendor;
const Services = @import("services.zig").Services;
const Snapshot = @import("manufacturing/scene.zig").Snapshot;
const allocator = std.heap.c_allocator;
const Object = qml.Object(SceneProbe);
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub const std_options: std.Options = .{ .logFn = log };
fn log(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

const SceneProbe = struct {
    snapshots: std.ArrayList(Snapshot) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{
            .{ "capture(QObject*,QObject*)", "int" },
            .{ "description(int,int)", "QVariantMap" },
            .{ "knobs(int)", "QVariantMap" },
            .{ "clear()", "void" },
            .{ "save(int,QUrl)", "QObject*" },
            .{ "uploadFields(int)", "QVariantMap" },
            .{ "reportFailure(QString)", "void" },
        }) |spec| {
            const method = builder.addMethod2(spec[0], spec[1]);
            method.delete();
        }
    }
    pub fn init(_: qt.QObject) !*SceneProbe {
        const self = try allocator.create(SceneProbe);
        self.* = .{};
        return self;
    }
    pub fn deinit(self: *SceneProbe) void {
        self.clear();
        self.snapshots.deinit(allocator);
        allocator.destroy(self);
    }
    fn clear(self: *SceneProbe) void {
        for (self.snapshots.items) |captured| captured.deinit();
        self.snapshots.clearRetainingCapacity();
    }
    fn snapshot(self: *SceneProbe, index: i32) !Snapshot {
        if (index < 0 or index >= self.snapshots.items.len) return error.InvalidSnapshotIndex;
        return self.snapshots.items[@intCast(index)];
    }
    pub fn dispatch(self: *SceneProbe, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (index) {
            0 => {
                const scene = qml.arg(?*anyopaque, args, 1).* orelse return error.MissingScene;
                const knobs = qml.arg(?*anyopaque, args, 2).* orelse return error.MissingKnobs;
                const captured = try Snapshot.capture(try @import("native/context.zig").library(), .{ .ptr = @ptrCast(scene) }, .{ .ptr = @ptrCast(knobs) });
                errdefer captured.deinit();
                try self.snapshots.append(allocator, captured);
                if (qml.result(i32, args)) |result| result.* = @intCast(self.snapshots.items.len - 1);
            },
            1, 2 => {
                const captured = try self.snapshot(qml.arg(i32, args, 1).*);
                const value = if (index == 1) try captured.description(qml.arg(i32, args, 2).*) else try qml.invoke(captured.archive.knobs, "getKeyValuePairs()", &.{});
                defer value.delete();
                try qml.store(args[0], qt.qmetatype_enums.Type.QVariantMap, value);
            },
            3 => self.clear(),
            4 => {
                const captured = try self.snapshot(qml.arg(i32, args, 1).*);
                const renderer = try @import("project/preview.zig").Renderer.create();
                defer renderer.deinit();
                const image = try renderer.render(captured.archive.library, @import("native/abi.zig").coreScene(@ptrCast(captured.archive.scene.ptr)), .visible_models);
                defer image.delete();
                if (image.isNull()) return error.ManufacturingThumbnailMissing;
                const configured = try @import("native/context.zig").get();
                const task = try captured.archive.saveFormTask(configured.api, .{ .ptr = @ptrCast(args[2].?) }, image);
                qt.QJSEngine.setObjectOwnership(task, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                qml.arg(?*anyopaque, args, 0).* = @ptrCast(task.ptr);
            },
            5 => {
                const captured = try self.snapshot(qml.arg(i32, args, 1).*);
                const value = try captured.uploadFields();
                defer value.delete();
                try qml.store(args[0], qt.qmetatype_enums.Type.QVariantMap, value);
            },
            6 => {
                const value = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
                defer value.delete();
                const text = value.toString(allocator);
                defer allocator.free(text);
                _ = write(2, text.ptr, text.len);
                _ = write(2, "\n", 1);
            },
            else => return error.InvalidSceneProbeMethod,
        }
    }
};

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_scene\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}
fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingManufacturingSceneArgument;
}
fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    qt.QCoreApplication.setAttribute(qt.qnamespace_enums.ApplicationAttribute.AA_ShareOpenGLContexts);
    const app = qt.QApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    qt.QCoreApplication.setApplicationName("Morpfer");
    qt.QCoreApplication.setOrganizationName("Morpfer");
    if (!qt.QResource.registerResource(try argument(args, "--resources"))) return error.ResourceRegistrationFailed;
    var vendor = try Vendor.open(init, try argument(args, "--vendor-library"));
    defer vendor.deinit();
    try vendor.registerTypes();
    const services = try Services.create(init.gpa, vendor.library, &vendor.plugin_manager);
    defer services.destroy(init.gpa);
    const lifecycle = try @import("app/lifecycle.zig").createSingleton();
    defer lifecycle.delete();
    const initialized = try qml.invoke(lifecycle, "completeDeferredInit()", &.{});
    initialized.delete();
    try @import("project/loader.zig").Loader.register();
    try Object.register("ManufacturingSceneFixture", "SceneProbe");
    const engine = qt.QQmlEngine.new();
    defer engine.delete();
    engine.onExit(exitQml);
    const component = qt.QQmlComponent.new2(engine);
    defer component.delete();
    const location = qt.QUrl.new3("qrc:/tests/manufacturing_scene/main.qml");
    defer location.delete();
    component.setData(@embedFile("main.qml"), location);
    if (!component.isReady()) return error.ManufacturingSceneQmlNotReady;
    const object = component.create(engine.rootContext());
    if (object.ptr == null) return error.ManufacturingSceneQmlCreationFailed;
    defer object.delete();
    if (qt.QCoreApplication.exec() != 0) return error.ManufacturingSceneChecksFailed;
}

fn exitQml(_: qt.QQmlEngine, status: i32) callconv(.c) void {
    qt.QCoreApplication.exit1(status);
}
