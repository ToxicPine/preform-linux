//! Original desktop URL API over the pinned SDK's QString constants.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native = @import("../native/abi.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Urls);
const dashboard_base = "https://dashboard.formlabs.com/";
const Method = enum(i32) { addUrlSourceFlags, addStringSourceFlags, openUrl, openString, getFeedbackURL, authURLWithChallenge };

pub fn createSingleton(library: ?native.Library) !qt.QObject {
    if (library) |sdk| {
        inline for (registry.namespaces) |namespace| {
            if (comptime std.mem.eql(u8, namespace.uri, "Core.Scene") and std.mem.eql(u8, namespace.name, "Workspace")) {
                const meta = qt.QMetaObject{ .ptr = @ptrCast(@constCast(sdk.pointer(*const anyopaque, namespace.meta_object))) };
                const enumeration = meta.enumerator(meta.indexOfEnumerator("Workspace"));
                defer enumeration.delete();
                const value_type = enumeration.metaType();
                defer value_type.delete();
                if (!value_type.isValid() or value_type.id() <= 0) return error.WorkspaceEnumUnavailable;
            }
        }
    }
    try Object.registerUncreatable("Core.UI.Native", "PreFormURLsObject");
    const object = try Object.create(null);
    errdefer object.delete();
    Object.from(object).library = library;
    if (abi.preform_register_native_singleton("Core.UI", "PreFormURLs", @ptrCast(object.ptr), null) < 0)
        return error.ExternalUrlsRegistrationFailed;
    return object;
}

fn specification(comptime name: []const u8) registry.DesktopUrl {
    return comptime for (registry.desktop_urls) |item| {
        if (std.mem.eql(u8, item.name, name)) break item;
    } else @compileError("Missing pinned desktop URL: " ++ name);
}

const Urls = struct {
    pub const qt_class_name = "PreForm::Core::UI::PreFormURLs";
    object: qt.QObject,
    library: ?native.Library = null,
    log: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{
            .{ "addSourceFlags(QUrl)", "QUrl" },
            .{ "addSourceFlags(QString)", "QString" },
            .{ "openExternalUrl(QUrl)", "void" },
            .{ "openExternalUrl(QString)", "void" },
            .{ "getFeedbackURL(PreForm::Core::Workspace,QString,QString,QString)", "QString" },
            .{ "authURLWithChallenge(QByteArray,QByteArray)", "QString" },
        }, 0..) |signature, index| {
            const method = builder.addMethod2(signature[0], signature[1]);
            method.setParameterNames(allocator, switch (@as(Method, @enumFromInt(index))) {
                .getFeedbackURL => &.{ "workspace", "username", "printerType", "preFormVersion" },
                .authURLWithChallenge => &.{ "verifier", "state" },
                else => &.{"url"},
            });
            method.delete();
        }
        for (registry.desktop_urls) |spec| {
            const property = builder.addProperty32(spec.name, "QString", -1);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Urls {
        const self = try allocator.create(Urls);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Urls) void {
        if (self.log) |object| object.delete();
        allocator.destroy(self);
    }
    fn read(self: *Urls, spec: registry.DesktopUrl) !qt.QVariant {
        return switch (spec.source) {
            .native => |offset| qml.variant(qt.qmetatype_enums.Type.QString, (self.library orelse return error.NativeUrlLibraryUnavailable).pointer(*const anyopaque, offset)),
            .dashboard => |suffix| result: {
                const text = try std.mem.concat(allocator, u8, &.{ dashboard_base, suffix });
                defer allocator.free(text);
                break :result qt.QVariant.new24(text);
            },
        };
    }
    fn nativeLog(self: *Urls) !qt.QObject {
        if (self.log) |object| return object;
        const library = self.library orelse return error.NativeUrlLibraryUnavailable;
        const spec = comptime for (registry.types) |item| {
            if (std.mem.eql(u8, item.uri, "SLog.Native") and std.mem.eql(u8, item.name, "SLog")) break item;
        } else @compileError("The pinned SDK must provide SLog");
        const id = abi.preform_register_meta_type(library.pointer(*const anyopaque, spec.meta_type));
        if (id <= 0) return error.NativeSLogTypeUnavailable;
        const size = qt.QMetaType.sizeOf(id);
        if (size <= 0) return error.NativeSLogSizeUnavailable;
        self.log = .{ .ptr = @ptrCast(abi.preform_create_native_qobject(
            library.pointer(*const anyopaque, spec.meta_type),
            "PreForm::SLog",
            @intCast(size),
        ) orelse return error.NativeSLogCreationFailed) };
        return self.log.?;
    }
    fn feedback(self: *Urls, args: qml.Args) !qt.QVariant {
        const log = try self.nativeLog();
        const session = try qml.invoke(log, "getSessionId()", &.{});
        defer session.delete();
        const computer = try qml.invoke(log, "getComputerId()", &.{});
        defer computer.delete();
        const session_text = session.toString(allocator);
        defer allocator.free(session_text);
        const computer_text = computer.toString(allocator);
        defer allocator.free(computer_text);
        const email = qml.variant(qt.qmetatype_enums.Type.QString, args[2].?);
        defer email.delete();
        const printer = qml.variant(qt.qmetatype_enums.Type.QString, args[3].?);
        defer printer.delete();
        const version = qml.variant(qt.qmetatype_enums.Type.QString, args[4].?);
        defer version.delete();
        const email_text = email.toString(allocator);
        defer allocator.free(email_text);
        const printer_text = printer.toString(allocator);
        defer allocator.free(printer_text);
        const version_text = version.toString(allocator);
        defer allocator.free(version_text);
        const query = qt.QUrlQuery.new();
        defer query.delete();
        query.addQueryItem("session_ID", session_text);
        query.addQueryItem("computer_ID", computer_text);
        const workspace = @as(*const i32, @ptrCast(@alignCast(args[1].?))).*;
        query.addQueryItem("source", switch (workspace) {
            0 => "default",
            1 => "dental",
            else => "",
        });
        if (email_text.len != 0) query.addQueryItem("dash", email_text);
        query.addQueryItem("channel", "release");
        query.addQueryItem("scene", printer_text);
        query.addQueryItem("v", version_text);
        const base = try self.read(specification("feedback"));
        defer base.delete();
        const base_text = base.toString(allocator);
        defer allocator.free(base_text);
        const url = qt.QUrl.new3(base_text);
        defer url.delete();
        url.setQuery2(query);
        const text = url.toString(allocator);
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    pub fn dispatch(self: *Urls, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = try self.read(registry.desktop_urls[@intCast(index)]);
            defer value.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
            return;
        }
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        if (method == .getFeedbackURL or method == .authURLWithChallenge) {
            const value = if (method == .getFeedbackURL) try self.feedback(args) else try authUrl(args);
            defer value.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
            return;
        }
        const is_url = method == .addUrlSourceFlags or method == .openUrl;
        const input = qml.variant(if (is_url) qt.qmetatype_enums.Type.QUrl else qt.qmetatype_enums.Type.QString, args[1].?);
        defer input.delete();
        const text = input.toString(allocator);
        defer allocator.free(text);
        const url = if (method == .addUrlSourceFlags)
            qt.QUrl.new2(qt.QUrl{ .ptr = @ptrCast(@constCast(input.constData().?)) })
        else
            qt.QUrl.new3(text);
        defer url.delete();
        const query = qt.QUrlQuery.new2(url);
        defer query.delete();
        // Append even if the caller already supplied utm_source, as upstream does.
        query.addQueryItem("utm_source", "preform");
        url.setQuery2(query);
        if (method == .openUrl or method == .openString) {
            _ = qt.QDesktopServices.openUrl(url);
        } else if (is_url) {
            const result = qt.QVariant.new26(url);
            defer result.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QUrl, result);
        } else {
            const target = url.toString(allocator);
            defer allocator.free(target);
            const result = qt.QVariant.new24(target);
            defer result.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QString, result);
        }
    }
};

fn authUrl(args: qml.Args) !qt.QVariant {
    const verifier = qml.variant(qt.qmetatype_enums.Type.QByteArray, args[1].?);
    defer verifier.delete();
    const state = qml.variant(qt.qmetatype_enums.Type.QByteArray, args[2].?);
    defer state.delete();
    const bytes = verifier.toByteArray(allocator);
    defer allocator.free(bytes);
    const state_text = state.toByteArray(allocator);
    defer allocator.free(state_text);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    var challenge: [43]u8 = undefined;
    _ = std.base64.url_safe_no_pad.Encoder.encode(&challenge, &hash);
    const query = qt.QUrlQuery.new();
    defer query.delete();
    query.addQueryItem("source", "pf");
    query.addQueryItem("code_challenge", &challenge);
    query.addQueryItem("state", state_text);
    const parameters = query.query(allocator);
    defer allocator.free(parameters);
    const text = try std.mem.concat(allocator, u8, &.{ dashboard_base, "#auth?", parameters });
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}
