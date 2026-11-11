//! Desktop model-source tracking using Qt's platform file notification backend.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(FileWatcher);
const MetaType = qt.qmetatype_enums.Type;

const Method = enum(i32) {
    modelFileUpdated,
    modelsWereReloaded,
    update,
    modelsFinishedReloading,
    userRequestedUpdate,
    userRequestedUpdateAll,
    qml_modelOutOfDate,
    qml_anyModelOutOfDate,
};

const Stamp = struct {
    exists: bool,
    size: i64,
    modified: i64,

    fn read(path: []const u8) Stamp {
        const info = qt.QFileInfo.new2(path);
        defer info.delete();
        const modified = info.lastModified();
        defer modified.delete();
        return .{ .exists = info.isFile(), .size = info.size(), .modified = modified.toMSecsSinceEpoch() };
    }
};

const Record = struct {
    id: qt.QVariant,
    key: []const u8,
    path: []const u8,
    observed: Stamp,
    dirty: bool = false,

    fn deinit(self: Record) void {
        self.id.delete();
        allocator.free(self.key);
        allocator.free(self.path);
    }
};

pub const FileWatcher = struct {
    object: qt.QObject,
    watcher: qt.QFileSystemWatcher,
    timer: qt.QTimer,
    records: std.ArrayList(Record) = .empty,
    changed_paths: std.StringHashMap(void),

    pub fn register() !void {
        try Object.register("PreFormLinux", "FileWatcher");
        try Object.alias("LibPreForm", "FileWatcher");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "modelFileUpdated(QVariantList,QVariantList,bool)", "modelsWereReloaded()" }) |signature| {
            const method = builder.addSignal(signature);
            method.delete();
        }
        inline for (.{ "update(QObject*)", "modelsFinishedReloading(QVariantList)", "userRequestedUpdate(QVariantList)", "userRequestedUpdateAll()" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        inline for (.{ "qml_modelOutOfDate(QVariant)", "qml_anyModelOutOfDate()" }) |signature| {
            const method = builder.addMethod2(signature, "bool");
            method.delete();
        }
    }

    pub fn init(object: qt.QObject) !*FileWatcher {
        const self = try allocator.create(FileWatcher);
        self.* = .{
            .object = object,
            .watcher = qt.QFileSystemWatcher.new3(object),
            .timer = qt.QTimer.new2(object),
            .changed_paths = std.StringHashMap(void).init(allocator),
        };
        self.timer.setSingleShot(true);
        self.timer.setInterval(100);
        self.timer.onTimeout(onTimeout);
        self.watcher.onFileChanged(onFileChanged);
        self.watcher.onDirectoryChanged(onDirectoryChanged);
        return self;
    }

    pub fn deinit(self: *FileWatcher) void {
        self.timer.delete();
        self.watcher.delete();
        for (self.records.items) |record| record.deinit();
        self.records.deinit(allocator);
        self.clearChanged();
        self.changed_paths.deinit();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *FileWatcher, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .modelFileUpdated, .modelsWereReloaded => {},
            .update => try self.update(.{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).*) }),
            .modelsFinishedReloading, .userRequestedUpdate => |method| {
                const list = qml.variant(MetaType.QVariantList, args[1].?);
                defer list.delete();
                const ids = list.toList(allocator);
                defer freeVariants(ids);
                if (method == .modelsFinishedReloading) {
                    for (ids) |id| {
                        if (self.find(id)) |record| {
                            record.dirty = false;
                            record.observed = Stamp.read(record.path);
                        }
                    }
                    try self.syncWatches();
                    var signal_args = [_]?*anyopaque{null};
                    Object.emit(self.object, @intFromEnum(Method.modelsWereReloaded), &signal_args);
                } else try self.notify(ids, true);
            },
            .userRequestedUpdateAll => {
                var ids: std.ArrayList(qt.QVariant) = .empty;
                defer ids.deinit(allocator);
                for (self.records.items) |record| try ids.append(allocator, record.id);
                try self.notify(ids.items, true);
            },
            .qml_modelOutOfDate => {
                const id = qt.QVariant{ .ptr = @ptrCast(args[1].?) };
                qml.arg(bool, args, 0).* = if (self.find(id)) |record| record.dirty else false;
            },
            .qml_anyModelOutOfDate => {
                var dirty = false;
                for (self.records.items) |record| dirty = dirty or record.dirty;
                qml.arg(bool, args, 0).* = dirty;
            },
        }
    }

    fn find(self: *FileWatcher, id: qt.QVariant) ?*Record {
        const key = id.toString(allocator);
        defer allocator.free(key);
        for (self.records.items) |*record| {
            if (std.mem.eql(u8, record.key, key)) return record;
        }
        return null;
    }

    fn update(self: *FileWatcher, scene: qt.QObject) !void {
        var next: std.ArrayList(Record) = .empty;
        var committed = false;
        errdefer if (!committed) {
            for (next.items) |record| record.deinit();
            next.deinit(allocator);
        };
        if (scene.ptr != null) {
            const property = scene.property("modelIds");
            defer property.delete();
            var list = qt.QVariant.new3(property);
            defer list.delete();
            if (std.mem.eql(u8, property.typeName(), "QJSValue")) {
                list.delete();
                const js = qt.QJSValue{ .ptr = @ptrCast(property.data().?) };
                list = js.toVariant();
            }
            const ids = list.toList(allocator);
            defer freeVariants(ids);
            for (ids) |id| {
                const path = try sourcePath(scene, id);
                errdefer allocator.free(path);
                const key = id.toString(allocator);
                errdefer allocator.free(key);
                var record: Record = .{ .id = qt.QVariant.new3(id), .key = key, .path = path, .observed = Stamp.read(path) };
                errdefer record.id.delete();
                if (self.find(id)) |old| {
                    if (std.mem.eql(u8, old.path, path)) {
                        record.observed = old.observed;
                        record.dirty = old.dirty;
                    }
                }
                try next.append(allocator, record);
            }
        }
        for (self.records.items) |record| record.deinit();
        self.records.deinit(allocator);
        self.records = next;
        committed = true;
        try self.syncWatches();
    }

    fn sourcePath(scene: qt.QObject, id: qt.QVariant) ![]const u8 {
        const meta = scene.metaObject();
        var index: i32 = 0;
        while (index < meta.methodCount()) : (index += 1) {
            const method = meta.method(index);
            defer method.delete();
            const name = method.name(allocator);
            defer allocator.free(name);
            if (!std.mem.eql(u8, name, "qml_modelIdToModel") or method.parameterCount() != 1) continue;
            const parameter_type = method.parameterMetaType(0);
            defer parameter_type.delete();
            const converted = qt.QVariant.new3(id);
            defer converted.delete();
            if (parameter_type.id() != MetaType.QVariant and !converted.convert(parameter_type)) return error.InvalidModelId;
            const argument = qt.QGenericArgument.new6(parameter_type.name(), if (parameter_type.id() == MetaType.QVariant) @ptrCast(id.ptr) else converted.constData());
            defer argument.delete();
            const result_type = method.returnMetaType();
            defer result_type.delete();
            const storage = qt.QVariant.new2(result_type);
            defer storage.delete();
            const result = qt.QGenericReturnArgument.new6(method.typeName(), storage.data());
            defer result.delete();
            if (!method.invoke42(scene, qt.qnamespace_enums.ConnectionType.DirectConnection, result, argument)) return error.ModelLookupFailed;
            const model_value = qt.QVariant.new3(if (result_type.id() == MetaType.QVariant)
                qt.QVariant{ .ptr = @ptrCast(storage.data().?) }
            else
                storage);
            defer model_value.delete();
            if (!model_value.convert2(MetaType.QObjectStar)) return error.InvalidModelType;
            const model = qt.QObject{ .ptr = @ptrCast(@as(*const ?*anyopaque, @ptrCast(@alignCast(model_value.constData().?))).*) };
            if (model.ptr == null) return error.ModelLookupFailed;
            // Upstream returns a fresh JS-owned wrapper. No JS wrapper is made
            // by this direct invocation, so release it after reading its name.
            defer if (std.mem.eql(u8, model.metaObject().className(), "PreForm::Core::QmlModel") and model.parent().ptr == null and qt.QQmlEngine.objectOwnership(model) == qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership) model.delete();
            const value = model.property("name");
            defer value.delete();
            const path = value.toString(allocator);
            defer allocator.free(path);
            const info = qt.QFileInfo.new2(path);
            defer info.delete();
            return info.absoluteFilePath(allocator);
        }
        return error.MissingModelLookup;
    }

    fn notify(self: *FileWatcher, ids: []qt.QVariant, user_invoked: bool) !void {
        if (ids.len == 0) return;
        var urls: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (urls.items) |url| url.delete();
            urls.deinit(allocator);
        }
        var valid_ids: std.ArrayList(qt.QVariant) = .empty;
        defer valid_ids.deinit(allocator);
        var seen = std.StringHashMap(void).init(allocator);
        defer seen.deinit();
        for (ids) |id| {
            const record = self.find(id) orelse continue;
            try valid_ids.append(allocator, record.id);
            if (seen.contains(record.path)) continue;
            try seen.put(record.path, {});
            const url = qt.QUrl.fromLocalFile(record.path);
            defer url.delete();
            const value = qt.QVariant.new26(url);
            errdefer value.delete();
            try urls.append(allocator, value);
        }
        if (urls.items.len == 0) return;
        const id_list = qt.QVariant.new20(valid_ids.items);
        defer id_list.delete();
        const url_list = qt.QVariant.new20(urls.items);
        defer url_list.delete();
        var user = user_invoked;
        var args = [_]?*anyopaque{ null, id_list.data(), url_list.data(), &user };
        Object.emit(self.object, @intFromEnum(Method.modelFileUpdated), &args);
    }

    fn syncWatches(self: *FileWatcher) !void {
        var wanted = std.StringHashMap(void).init(allocator);
        defer wanted.deinit();
        for (self.records.items) |record| {
            if (qt.QFileInfo.exists2(record.path)) try wanted.put(record.path, {});
            var parent = std.Io.Dir.path.dirname(record.path);
            while (parent) |path| {
                if (qt.QFileInfo.exists2(path)) {
                    try wanted.put(path, {});
                    break;
                }
                parent = std.Io.Dir.path.dirname(path);
            }
        }
        const files = self.watcher.files(allocator);
        defer freeStrings(files);
        const directories = self.watcher.directories(allocator);
        defer freeStrings(directories);
        for (files) |path| if (!wanted.contains(path)) {
            _ = self.watcher.removePath(path);
        };
        for (directories) |path| if (!wanted.contains(path)) {
            _ = self.watcher.removePath(path);
        };
        var iterator = wanted.keyIterator();
        while (iterator.next()) |path| {
            if (!contains(files, path.*) and !contains(directories, path.*) and !self.watcher.addPath(path.*) and qt.QFileInfo.exists2(path.*))
                return error.FileWatchFailed;
        }
    }

    fn scan(self: *FileWatcher) !void {
        var ids: std.ArrayList(qt.QVariant) = .empty;
        defer {
            for (ids.items) |id| id.delete();
            ids.deinit(allocator);
        }
        for (self.records.items) |*record| {
            const stamp = Stamp.read(record.path);
            if (!std.meta.eql(stamp, record.observed) or self.changed_paths.contains(record.path)) {
                record.observed = stamp;
                record.dirty = true;
                if (stamp.exists) try ids.append(allocator, qt.QVariant.new3(record.id));
            }
        }
        self.clearChanged();
        try self.syncWatches();
        try self.notify(ids.items, false);
    }

    fn clearChanged(self: *FileWatcher) void {
        var keys = self.changed_paths.keyIterator();
        while (keys.next()) |key| allocator.free(key.*);
        self.changed_paths.clearRetainingCapacity();
    }

    fn onFileChanged(watcher: qt.QFileSystemWatcher, path: [*:0]const u8) callconv(.c) void {
        const self = Object.from(watcher.parent());
        const text = std.mem.span(path);
        if (!self.changed_paths.contains(text)) {
            const copy = allocator.dupe(u8, text) catch @panic("Out of memory");
            self.changed_paths.put(copy, {}) catch @panic("Out of memory");
        }
        self.timer.start(100);
    }

    fn onDirectoryChanged(watcher: qt.QFileSystemWatcher, _: [*:0]const u8) callconv(.c) void {
        Object.from(watcher.parent()).timer.start(100);
    }

    fn onTimeout(timer: qt.QTimer) callconv(.c) void {
        const self = Object.from(timer.parent());
        self.scan() catch |err| {
            std.log.err("File watcher: {s}", .{@errorName(err)});
            qt.QCoreApplication.exit1(1);
        };
    }
};

fn contains(strings: []const []const u8, text: []const u8) bool {
    for (strings) |value| if (std.mem.eql(u8, value, text)) return true;
    return false;
}

fn freeStrings(strings: []const []const u8) void {
    for (strings) |value| allocator.free(value);
    allocator.free(strings);
}

fn freeVariants(values: []qt.QVariant) void {
    for (values) |value| value.delete();
    allocator.free(values);
}
