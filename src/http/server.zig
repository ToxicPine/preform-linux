//! Original desktop HTTP controls, backed by the live project and native REST API.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const Library = @import("../native/abi.zig").Library;
const Shared = @import("../native/shared.zig").Shared;
const DesktopProjects = @import("project.zig").DesktopProjects;
const Listener = @import("transport.zig").Listener;
const allocator = std.heap.c_allocator;
const Object = qml.Object(EmbeddedServer);
const class_name = "PreForm::LibPreForm::EmbeddedHttpServer";
const StartError = enum(i32) { None, PortInUse, Other };
const StartTrigger = enum(i32) { Dialog, Autostart };
const StopTrigger = enum(i32) { Menu, AppQuit };
const enum_specs = .{ .{ "StartError", StartError }, .{ "StartTrigger", StartTrigger }, .{ "StopTrigger", StopTrigger } };
var enum_types: [enum_specs.len]i32 = @splat(0);
const Property = enum(i32) { running, port, url, lastStartError, lastStartErrorString };
const Method = enum(i32) { runningChanged, lastStartErrorChanged, startServer, stopServer, copyUrlToClipboard };

const Reference = struct { library: Library, api: Shared, projects: DesktopProjects };

pub fn createSingleton(library: Library, api: *const Shared, provider: qt.QObject, scene: qt.QObject, history: qt.QObject) !qt.QObject {
    if (enum_types[0] == 0) {
        inline for (enum_specs, 0..) |spec, index| {
            enum_types[index] = abi.preform_register_enum_type(class_name ++ "::" ++ spec[0], false);
            if (enum_types[index] <= 0) return error.HttpServerEnumRegistrationFailed;
        }
        try Object.registerUncreatable("LibPreForm", "EmbeddedHttpServer");
    }
    const object = try Object.create(null);
    errdefer object.delete();
    const projects = try DesktopProjects.create(library, provider, scene, history, 30);
    Object.from(object).reference = .{ .library = library, .api = api.clone(library), .projects = projects };
    if (abi.preform_register_native_singleton("LibPreForm.Native", "EmbeddedHttpServer", @ptrCast(object.ptr), null) < 0)
        return error.HttpServerSingletonRegistrationFailed;
    return object;
}

const EmbeddedServer = struct {
    pub const qt_class_name = class_name;
    object: qt.QObject,
    reference: ?Reference = null,
    listener: ?Listener = null,
    last_error: StartError = .None,
    error_text: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (enum_specs, 0..) |spec, index| {
            const enumeration = builder.addEnumerator(spec[0]);
            defer enumeration.delete();
            enumeration.setIsScoped(true);
            const meta_type = qt.QMetaType.new4(enum_types[index]);
            defer meta_type.delete();
            enumeration.setMetaType(meta_type);
            inline for (std.enums.values(spec[1])) |value| _ = enumeration.addKey(@tagName(value), @intFromEnum(value));
        }
        inline for (.{ "runningChanged()", "lastStartErrorChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        const start_method = builder.addMethod2("startServer(int,StartTrigger)", "bool");
        start_method.setParameterNames(allocator, &.{ "port", "trigger" });
        start_method.delete();
        const stop_method = builder.addMethod2("stopServer(StopTrigger)", "void");
        stop_method.setParameterNames(allocator, &.{"trigger"});
        stop_method.delete();
        const copy = builder.addMethod2("copyUrlToClipboard()", "void");
        copy.setConst();
        copy.delete();
        inline for (std.enums.values(Property)) |field| {
            const type_name = switch (field) {
                .running => "bool",
                .port => "int",
                .url, .lastStartErrorString => "QString",
                .lastStartError => "StartError",
            };
            const meta_type = qt.QMetaType.new4(switch (field) {
                .running => qt.qmetatype_enums.Type.Bool,
                .port => qt.qmetatype_enums.Type.Int,
                .url, .lastStartErrorString => qt.qmetatype_enums.Type.QString,
                .lastStartError => enum_types[0],
            });
            defer meta_type.delete();
            const property = builder.addProperty4(@tagName(field), type_name, meta_type, @intFromEnum(if (field == .lastStartError or field == .lastStartErrorString) Method.lastStartErrorChanged else Method.runningChanged));
            property.setReadable(true);
            property.setWritable(false);
            property.setDesignable(true);
            property.setStored(true);
            property.setEnumOrFlag(field == .lastStartError);
            property.delete();
        }
    }
    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        for (enum_types) |type_id| if (!abi.preform_set_enum_owner(type_id, @ptrCast(meta.ptr))) return error.HttpServerEnumOwnerRegistrationFailed;
        if (!abi.preform_set_method_argument_type(@ptrCast(meta.ptr), "startServer(int,StartTrigger)", 1, enum_types[1]) or
            !abi.preform_set_method_argument_type(@ptrCast(meta.ptr), "stopServer(StopTrigger)", 0, enum_types[2]))
            return error.HttpServerMethodEnumRegistrationFailed;
    }
    pub fn init(object: qt.QObject) !*EmbeddedServer {
        const self = try allocator.create(EmbeddedServer);
        self.* = .{ .object = object, .error_text = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *EmbeddedServer) void {
        if (self.listener) |listener| listener.close();
        if (self.reference) |*reference| {
            reference.projects.deinit();
            reference.api.release(reference.library);
        }
        self.error_text.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *EmbeddedServer, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .running => qml.arg(bool, args, 0).* = self.listener != null,
                .port => qml.arg(i32, args, 0).* = self.port(),
                .lastStartError => qml.arg(i32, args, 0).* = @intFromEnum(self.last_error),
                .lastStartErrorString => try qml.store(args[0], qt.qmetatype_enums.Type.QString, self.error_text),
                .url => {
                    const value = try self.url();
                    defer value.delete();
                    try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
                },
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .startServer => {
                    const started = try self.start(qml.arg(i32, args, 1).*);
                    if (qml.result(bool, args)) |result| result.* = started;
                },
                .stopServer => self.stop(),
                .copyUrlToClipboard => {
                    const value = try self.url();
                    defer value.delete();
                    const text = value.toString(allocator);
                    defer allocator.free(text);
                    qt.QGuiApplication.clipboard().setText(text);
                },
                else => {},
            }
        }
    }
    fn port(self: *const EmbeddedServer) i32 {
        return if (self.listener) |listener| listener.tcp.serverPort() else 0;
    }
    fn url(self: *const EmbeddedServer) !qt.QVariant {
        const text = if (self.listener != null) try std.fmt.allocPrint(allocator, "http://localhost:{d}", .{self.port()}) else try allocator.dupe(u8, "");
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    fn setError(self: *EmbeddedServer, code: StartError, text: []const u8) void {
        self.last_error = code;
        self.error_text.delete();
        self.error_text = qt.QVariant.new24(text);
        self.emit(.lastStartErrorChanged);
    }
    fn start(self: *EmbeddedServer, requested: i32) !bool {
        if (self.listener != null) {
            if (self.port() == requested) return true;
            const message = try std.fmt.allocPrint(allocator, "Already running on port {d}", .{self.port()});
            defer allocator.free(message);
            self.setError(.Other, message);
            return false;
        }
        if (requested < 1024 or requested > 65535) {
            const message = try std.fmt.allocPrint(allocator, "Port {d} is outside 1024-65535", .{requested});
            defer allocator.free(message);
            self.setError(.Other, message);
            return false;
        }
        const reference = self.reference orelse return error.HttpServerNotConfigured;
        const listener = try Listener.open(reference.library, &reference.api, &reference.projects.shared, @intCast(requested));
        if (!listener.tcp.isListening()) {
            defer listener.close();
            const message = listener.tcp.errorString(allocator);
            defer allocator.free(message);
            self.setError(if (listener.tcp.serverError() == qt.qabstractsocket_enums.SocketError.AddressInUseError) .PortInUse else .Other, message);
            return false;
        }
        self.listener = listener;
        self.setError(.None, "");
        self.emit(.runningChanged);
        return true;
    }
    fn stop(self: *EmbeddedServer) void {
        const listener = self.listener orelse return;
        self.listener = null;
        listener.close();
        self.emit(.runningChanged);
    }
    fn emit(self: *EmbeddedServer, signal: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
};
