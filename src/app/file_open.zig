//! Original file/open-login queue, including the desktop's delayed notifications.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Cache);
const Signal = enum(i32) { addedFileUrl, haveFileUrlsChanged, hasNewLoginUrl };
const Method = enum(i32) { addFileUrl = std.enums.values(Signal).len, popFileUrls, getLoginUrl };
var url_list_type: i32 = 0;

pub fn createSingleton() !qt.QObject {
    url_list_type = try abi.urlListType();
    try Object.registerUncreatable("LibPreForm.Native", "PreFormFileOpenEventCache");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "PreFormFileOpenEventCache", @ptrCast(object.ptr), null) < 0)
        return error.FileOpenCacheRegistrationFailed;
    return object;
}

pub fn add(object: qt.QObject, url: qt.QUrl) !void {
    try Object.from(object).add(url);
}

const Cache = struct {
    pub const qt_class_name = "PreForm::LibPreForm::PreFormFileOpenEventCache";
    object: qt.QObject,
    urls: std.ArrayList(qt.QVariant) = .empty,
    login: qt.QVariant,
    added: qt.QTimer,
    changed: qt.QTimer,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal_name| {
            const signal = builder.addSignal(@tagName(signal_name) ++ "()");
            signal.delete();
        }
        inline for (std.enums.values(Method)) |method_name| {
            const method = builder.addSlot(@tagName(method_name) ++ (if (method_name == .addFileUrl) "(QUrl)" else "()"));
            method.setReturnType(switch (method_name) {
                .addFileUrl => "void",
                .popFileUrls => "QList<QUrl>",
                .getLoginUrl => "QUrl",
            });
            if (method_name == .addFileUrl) method.setParameterNames(allocator, &.{"url"});
            method.delete();
        }
        const property = builder.addProperty32("haveFileUrls", "bool", @intFromEnum(Signal.haveFileUrlsChanged));
        property.setReadable(true);
        property.setWritable(false);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Cache {
        const self = try allocator.create(Cache);
        const empty = qt.QUrl.new();
        defer empty.delete();
        self.* = .{
            .object = object,
            .login = qt.QVariant.new26(empty),
            .added = qt.QTimer.new2(object),
            .changed = qt.QTimer.new2(object),
        };
        self.added.setSingleShot(true);
        self.changed.setSingleShot(true);
        return self;
    }
    pub fn ready(self: *Cache) !void {
        self.added.onTimeout(notifyAdded);
        self.changed.onTimeout(notifyChanged);
        self.object.onEventFilter(fileEvent);
        qt.QCoreApplication.instance().installEventFilter(self.object);
    }
    pub fn deinit(self: *Cache) void {
        qt.QCoreApplication.instance().removeEventFilter(self.object);
        self.added.delete();
        self.changed.delete();
        self.clear();
        self.urls.deinit(allocator);
        self.login.delete();
        allocator.destroy(self);
    }
    fn clear(self: *Cache) void {
        for (self.urls.items) |url| url.delete();
        self.urls.clearRetainingCapacity();
    }
    fn emit(self: *Cache, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn notifyAdded(timer: qt.QTimer) callconv(.c) void {
        Object.from(timer.parent()).emit(.addedFileUrl);
    }
    fn notifyChanged(timer: qt.QTimer) callconv(.c) void {
        Object.from(timer.parent()).emit(.haveFileUrlsChanged);
    }
    fn fileEvent(object: qt.QObject, watched: qt.QObject, event: qt.QEvent) callconv(.c) bool {
        if (@intFromPtr(watched.ptr) != @intFromPtr(qt.QCoreApplication.instance().ptr) or
            event.type() != qt.qcoreevent_enums.Type.FileOpen) return false;
        const input = qt.QFileOpenEvent{ .ptr = @ptrCast(event.ptr) };
        const url = input.url();
        defer url.delete();
        Object.from(object).add(url) catch |failure| {
            std.debug.print("{{\"event\":\"file_open_failed\",\"code\":\"{s}\"}}\n", .{@errorName(failure)});
            std.process.exit(1);
        };
        return true;
    }
    fn add(self: *Cache, url: qt.QUrl) !void {
        const text = url.toString(allocator);
        defer allocator.free(text);
        const value = qt.QVariant.new26(url);
        if (std.mem.startsWith(u8, text, "preform://login")) {
            self.login.delete();
            self.login = value;
            self.emit(.hasNewLoginUrl);
        } else {
            errdefer value.delete();
            try self.urls.append(allocator, value);
            self.added.start(500);
            if (self.urls.items.len == 1) self.changed.start(500);
        }
    }
    fn pop(self: *Cache) !qt.QVariant {
        const values = qt.QVariant.new20(self.urls.items);
        defer values.delete();
        const result = try abi.urlList(values);
        self.clear();
        self.changed.start(500);
        return result;
    }
    pub fn dispatch(self: *Cache, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => if (qml.result(bool, args)) |result| {
                result.* = self.urls.items.len != 0;
            },
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => {
                if (index < std.enums.values(Signal).len) return self.emit(@enumFromInt(index));
                switch (@as(Method, @enumFromInt(index))) {
                    .addFileUrl => try self.add(.{ .ptr = @ptrCast(args[1].?) }),
                    .popFileUrls => {
                        const result = try self.pop();
                        defer result.delete();
                        try qml.store(args[0], url_list_type, result);
                    },
                    .getLoginUrl => try qml.store(args[0], qt.qmetatype_enums.Type.QUrl, self.login),
                }
            },
            else => {},
        }
    }
};
