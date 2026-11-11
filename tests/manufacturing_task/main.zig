const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("qt/object.zig");
const Vendor = @import("native/vendor.zig").Vendor;
const Services = @import("services.zig").Services;
const allocator = std.heap.c_allocator;
const Object = qml.Object(TaskProbe);
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub const std_options: std.Options = .{ .logFn = log };
fn log(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

const TaskProbe = struct {
    object: qt.QObject,
    notifications: i32 = 0,
    cancel_on_result: bool = false,
    active_task: ?qt.QObject = null,
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{
            .{ "future()", "QObject*" },
            .{ "upload(QObject*,QString)", "QObject*" },
            .{ "release(QObject*)", "void" },
            .{ "reportFailure(QString)", "void" },
            .{ "notifications()", "int" },
        }) |spec| {
            const method = builder.addMethod2(spec[0], spec[1]);
            method.delete();
        }
    }
    pub fn init(object: qt.QObject) !*TaskProbe {
        const self = try allocator.create(TaskProbe);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *TaskProbe) void {
        allocator.destroy(self);
    }
    fn notified(self: *TaskProbe) !void {
        self.notifications += 1;
        if (self.cancel_on_result) {
            const canceled = try qml.invoke(self.active_task.?, "cancel()", &.{});
            canceled.delete();
        }
    }
    pub fn dispatch(self: *TaskProbe, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (index) {
            0 => {
                const context = try @import("native/context.zig").get();
                const type_id = @import("qt/abi.zig").preform_register_meta_type(context.library.pointer(*const anyopaque, @import("server_registry").objects.url_future.meta_type));
                const future = qt.QMetaType.create(type_id) orelse return error.NativeUrlFutureCreationFailed;
                self.notifications = 0;
                if (!@import("qt/relay.zig").onSignal(qt.QObject{ .ptr = @ptrCast(future) }, "isFinishedChanged()", self.object, self, "manufacturing_task_test", notified)) return error.FutureNotificationConnectionFailed;
                qml.arg(?*anyopaque, args, 0).* = future;
            },
            1 => {
                const context = try @import("native/context.zig").get();
                const future = qml.arg(?*anyopaque, args, 1).* orelse return error.MissingFuture;
                const token_value = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
                defer token_value.delete();
                const token = token_value.toString(allocator);
                defer allocator.free(token);
                const project = qt.QObject{ .ptr = @ptrCast(context.project_info) };
                const scene_value = project.property("scene");
                defer scene_value.delete();
                const knobs_value = project.property("activeKnobs");
                defer knobs_value.delete();
                const scene = @as(*const ?*anyopaque, @ptrCast(@alignCast(scene_value.constData().?))).* orelse return error.MissingScene;
                const knobs = @as(*const ?*anyopaque, @ptrCast(@alignCast(knobs_value.constData().?))).* orelse return error.MissingKnobs;
                const task = try @import("manufacturing/task.zig").create(context.library, context.api, .{ .ptr = @ptrCast(scene) }, .{ .ptr = @ptrCast(knobs) }, .{ .ptr = @ptrCast(future) }, token);
                self.active_task = task;
                self.cancel_on_result = std.mem.eql(u8, token, "cancel_result");
                qml.arg(?*anyopaque, args, 0).* = @ptrCast(task.ptr);
            },
            2 => {
                const object = qml.arg(?*anyopaque, args, 1).* orelse return;
                (qt.QObject{ .ptr = @ptrCast(object) }).deleteLater();
            },
            3 => {
                const value = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
                defer value.delete();
                const text = value.toString(allocator);
                defer allocator.free(text);
                _ = write(2, text.ptr, text.len);
                _ = write(2, "\n", 1);
            },
            4 => qml.arg(i32, args, 0).* = self.notifications,
            else => return error.InvalidTaskProbeMethod,
        }
    }
};

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"manufacturing_task\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}
fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingManufacturingTaskArgument;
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
    try Object.register("ManufacturingTaskFixture", "TaskProbe");
    const engine = qt.QQmlEngine.new();
    defer engine.delete();
    engine.onExit(exitQml);
    const component = qt.QQmlComponent.new2(engine);
    defer component.delete();
    const location = qt.QUrl.new3("qrc:/tests/manufacturing_task/main.qml");
    defer location.delete();
    component.setData(@embedFile("main.qml"), location);
    if (!component.isReady()) return error.ManufacturingTaskQmlNotReady;
    const object = component.create(engine.rootContext());
    if (object.ptr == null) return error.ManufacturingTaskQmlCreationFailed;
    defer object.delete();
    if (qt.QCoreApplication.exec() != 0) return error.ManufacturingTaskChecksFailed;
}

fn exitQml(_: qt.QQmlEngine, status: i32) callconv(.c) void {
    qt.QCoreApplication.exit1(status);
}
