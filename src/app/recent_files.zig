//! Desktop recent-file ordering and encoded QSettings persistence.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Registry);
const Method = enum(i32) { allFilesListChanged, addNewRecentFiles, clearPaths, makeUserVisiblePathFromUrl };
const key = "recentFileUrls_2";
const limit = 14;

pub fn createSingleton() !qt.QObject {
    _ = try abi.urlListType();
    try Object.registerUncreatable("LibPreForm.Native", "RecentFilesRegistry");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "RecentFilesRegistry", @ptrCast(object.ptr), null) < 0)
        return error.RecentFilesRegistrationFailed;
    return object;
}

const Registry = struct {
    pub const qt_class_name = "PreForm::LibPreForm::RecentFilesRegistry";
    object: qt.QObject,
    settings: qt.QSettings,
    urls: std.ArrayList(qt.QVariant) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        builder.addSignal("allFilesListChanged()").delete();
        inline for (.{ .{ "addNewRecentFiles(QList<QUrl>)", "void", "fileUrls" }, .{ "clearPaths()", "void", "" }, .{ "makeUserVisiblePathFromUrl(QUrl)", "QString", "url" } }) |spec| {
            const method = builder.addMethod2(spec[0], spec[1]);
            if (spec[2].len != 0) method.setParameterNames(allocator, &.{spec[2]});
            if (std.mem.eql(u8, spec[1], "QString")) method.setConst();
            method.delete();
        }
        const property = builder.addProperty32("allFilesList", "QList<QUrl>", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.setEnumOrFlag(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Registry {
        const self = try allocator.create(Registry);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object) };
        self.settings.beginGroup("RecentFilesRegistry");
        return self;
    }
    pub fn ready(self: *Registry) !void {
        const fallback = qt.QVariant.new24("");
        defer fallback.delete();
        const stored = self.settings.value(key, fallback);
        defer stored.delete();
        const encoded = stored.toString(allocator);
        defer allocator.free(encoded);
        var entries = std.mem.splitScalar(u8, encoded, '&');
        while (entries.next()) |entry| {
            const text = qt.QByteArray.fromBase64(allocator, entry);
            defer allocator.free(text);
            const url = qt.QUrl.new3(text);
            defer url.delete();
            if (!url.isEmpty()) {
                const value = qt.QVariant.new26(url);
                errdefer value.delete();
                try self.urls.append(allocator, value);
            }
        }
        self.trim();
        self.emit();
    }
    pub fn deinit(self: *Registry) void {
        self.clear();
        self.urls.deinit(allocator);
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    fn clear(self: *Registry) void {
        for (self.urls.items) |value| value.delete();
        self.urls.clearRetainingCapacity();
    }
    fn trim(self: *Registry) void {
        while (self.urls.items.len > limit) self.urls.pop().?.delete();
    }
    fn emit(self: *Registry) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    fn persist(self: *Registry) !void {
        var encoded: std.ArrayList(u8) = .empty;
        defer encoded.deinit(allocator);
        for (self.urls.items, 0..) |value, index| {
            if (index != 0) try encoded.append(allocator, '&');
            const text = value.toString(allocator);
            defer allocator.free(text);
            const length = std.base64.standard.Encoder.calcSize(text.len);
            const offset = encoded.items.len;
            try encoded.resize(allocator, offset + length);
            _ = std.base64.standard.Encoder.encode(encoded.items[offset..], text);
        }
        const value = qt.QVariant.new24(encoded.items);
        defer value.delete();
        self.settings.setValue(key, value);
        // The desktop notifies even for empty input or an already empty list.
        self.emit();
    }
    fn add(self: *Registry, input: qt.QUrl) !void {
        if (input.isEmpty()) return;
        const path = input.path1(allocator, qt.qurl_enums.ComponentFormattingOption.FullyDecoded);
        defer allocator.free(path);
        const url = if (qt.QDir.isRelativePath(path)) absolute: {
            const directory = qt.QDir.new2();
            defer directory.delete();
            const full = directory.absoluteFilePath(allocator, path);
            defer allocator.free(full);
            break :absolute qt.QUrl.fromLocalFile(full);
        } else qt.QUrl.new2(input);
        defer url.delete();
        const text = url.toString(allocator);
        defer allocator.free(text);
        var index: usize = 0;
        while (index < self.urls.items.len) {
            const old = self.urls.items[index].toString(allocator);
            defer allocator.free(old);
            if (std.mem.eql(u8, text, old)) self.urls.orderedRemove(index).delete() else index += 1;
        }
        const value = qt.QVariant.new26(url);
        errdefer value.delete();
        try self.urls.insert(allocator, 0, value);
        self.trim();
    }
    pub fn dispatch(self: *Registry, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => {
                const values = qt.QVariant.new20(self.urls.items);
                defer values.delete();
                const result = try abi.urlList(values);
                defer result.delete();
                try qml.store(args[0], try abi.urlListType(), result);
            },
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => switch (@as(Method, @enumFromInt(index))) {
                .allFilesListChanged => self.emit(),
                .addNewRecentFiles => {
                    const value = qml.variant(try abi.urlListType(), args[1].?);
                    defer value.delete();
                    const values = value.toList(allocator);
                    defer {
                        for (values) |item| item.delete();
                        allocator.free(values);
                    }
                    for (values) |item| {
                        const url = item.toUrl();
                        defer url.delete();
                        try self.add(url);
                    }
                    try self.persist();
                },
                .clearPaths => {
                    self.clear();
                    try self.persist();
                },
                .makeUserVisiblePathFromUrl => {
                    const url = qt.QUrl{ .ptr = @ptrCast(args[1].?) };
                    const path = url.toLocalFile(allocator);
                    defer allocator.free(path);
                    const text = qt.QDir.toNativeSeparators(allocator, path);
                    defer allocator.free(text);
                    const value = qt.QVariant.new24(text);
                    defer value.delete();
                    try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
                },
            },
            else => {},
        }
    }
};
