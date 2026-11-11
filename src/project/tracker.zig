//! Saved-project state; scene comparisons use the pinned SDK's own semantics.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native = @import("../native/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Tracker);
const MetaType = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;

const Method = enum(i32) {
    isProjectDirtyChanged,
    isProjectEmptyChanged,
    isActiveBuildVolumeDirtyChanged,
    isActiveBuildVolumeEmptyChanged,
    hasProjectUrlChanged,
    projectUrlChanged,
    projectDisplayNameChanged,
    stageProjectNameChanged,
    jobTitleChanged,
    buildVolumeModified,
    buildVolumesAdded,
    buildVolumesRemoved,
    activeBuildVolumeIndexChanged,
    projectNameChanged,
    startProjectTracking,
    resetProjectTracking,
    resetBuildVolumeTracking,
    resetActiveBuildVolumeTracking,
    resetProjectUrl,
};
const Property = enum(i32) {
    isProjectDirty,
    isProjectEmpty,
    isActiveBuildVolumeDirty,
    isActiveBuildVolumeEmpty,
    hasProjectUrl,
    projectUrl,
    projectDisplayName,
    stagedProjectName,
    jobTitle,
};
const Status = struct {
    dirty: bool = false,
    empty: bool = true,
    active_dirty: bool = false,
    active_empty: bool = true,
};
const Record = struct {
    name: []const u8,
    // A constructed C++ scene stays at the same address even when records move.
    scene: *native.Scene,
    dirty: bool = false,
    empty: bool,

    fn deinit(self: Record, library: native.Library) void {
        library.function(.destroy_core_scene)(self.scene);
        allocator.destroy(self.scene);
        allocator.free(self.name);
    }
};
const connections = .{
    .{ "2buildVolumeModified(int)", "1buildVolumeModified(int)" },
    .{ "2buildVolumeDataChanged(int)", "1buildVolumeModified(int)" },
    .{ "2buildVolumesAdded(int,int)", "1buildVolumesAdded(int,int)" },
    .{ "2buildVolumesRemoved(int,int)", "1buildVolumesRemoved(int,int)" },
    .{ "2activeBuildVolumeIndexChanged()", "1activeBuildVolumeIndexChanged()" },
    .{ "2projectNameChanged()", "1projectNameChanged()" },
    .{ "2activeBuildVolumeDisplayNameChanged()", "2jobTitleChanged()" },
};

pub const Tracker = struct {
    pub const qt_class_name = "PreForm::LibPreForm::ProjectModifiedTracker";
    object: qt.QObject,
    provider: qt.QObject,
    services: native_context.Context,
    enabled: bool = false,
    structural_dirty: bool = false,
    records: std.ArrayList(Record) = .empty,
    project_name: []const u8,
    staged_name: qt.QVariant,
    url: qt.QUrl,
    status: Status = .{},
    subscriptions: [connections.len]?qt.QMetaObject__Connection = @splat(null),

    pub fn register() !void {
        try Object.register("LibPreForm.Native", "ProjectModifiedTracker");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{
            "isProjectDirtyChanged()",           "isProjectEmptyChanged()",   "isActiveBuildVolumeDirtyChanged()",
            "isActiveBuildVolumeEmptyChanged()", "hasProjectUrlChanged()",    "projectUrlChanged()",
            "projectDisplayNameChanged()",       "stageProjectNameChanged()", "jobTitleChanged()",
        }) |signature| {
            const method = builder.addSignal(signature);
            method.delete();
        }
        inline for (.{
            "buildVolumeModified(int)",        "buildVolumesAdded(int,int)",    "buildVolumesRemoved(int,int)",
            "activeBuildVolumeIndexChanged()", "projectNameChanged()",          "startProjectTracking()",
            "resetProjectTracking()",          "resetBuildVolumeTracking(int)", "resetActiveBuildVolumeTracking()",
            "resetProjectUrl()",
        }, 0..) |signature, index| {
            const method = builder.addSlot(signature);
            if (index < 5) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (.{
            .{ "isProjectDirty", "bool", Method.isProjectDirtyChanged, false },
            .{ "isProjectEmpty", "bool", Method.isProjectEmptyChanged, false },
            .{ "isActiveBuildVolumeDirty", "bool", Method.isActiveBuildVolumeDirtyChanged, false },
            .{ "isActiveBuildVolumeEmpty", "bool", Method.isActiveBuildVolumeEmptyChanged, false },
            .{ "hasProjectUrl", "bool", Method.hasProjectUrlChanged, false },
            .{ "projectUrl", "QUrl", Method.projectUrlChanged, true },
            .{ "projectDisplayName", "QString", Method.projectDisplayNameChanged, false },
            .{ "stagedProjectName", "QString", Method.stageProjectNameChanged, true },
            .{ "jobTitle", "QString", Method.jobTitleChanged, false },
        }) |entry| {
            const property = builder.addProperty32(entry[0], entry[1], @intFromEnum(entry[2]));
            property.setReadable(true);
            property.setWritable(entry[3]);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Tracker {
        const services = try native_context.get();
        const name = try allocator.dupe(u8, "");
        errdefer allocator.free(name);
        const self = try allocator.create(Tracker);
        self.* = .{
            .object = object,
            .provider = .{ .ptr = @ptrCast(services.project_info) },
            .services = services,
            .project_name = name,
            .staged_name = qt.QVariant.new24(""),
            .url = qt.QUrl.new(),
        };
        return self;
    }

    pub fn ready(self: *Tracker) !void {
        // Dynamic slots are visible only after Object installs the meta-object.
        inline for (connections, 0..) |pair, index| {
            const connection = qt.QObject.connect5(self.provider, pair[0], self.object, pair[1], qt.qnamespace_enums.ConnectionType.UniqueConnection);
            self.subscriptions[index] = connection;
        }
    }

    pub fn deinit(self: *Tracker) void {
        for (self.subscriptions) |subscription| {
            if (subscription) |connection| {
                _ = qt.QObject.disconnect5(connection);
                connection.delete();
            }
        }
        self.clearRecords();
        self.url.delete();
        self.staged_name.delete();
        allocator.free(self.project_name);
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Tracker, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .isProjectDirty => qml.arg(bool, args, 0).* = self.status.dirty,
                .isProjectEmpty => qml.arg(bool, args, 0).* = self.status.empty,
                .isActiveBuildVolumeDirty => qml.arg(bool, args, 0).* = self.status.active_dirty,
                .isActiveBuildVolumeEmpty => qml.arg(bool, args, 0).* = self.status.active_empty,
                .hasProjectUrl => qml.arg(bool, args, 0).* = !self.url.isEmpty(),
                .projectUrl => copyValue(MetaType.QUrl, args[0].?, @ptrCast(self.url.ptr)),
                .stagedProjectName => copyValue(MetaType.QString, args[0].?, self.staged_name.constData().?),
                .projectDisplayName => {
                    qt.QMetaType.destruct(MetaType.QString, args[0].?);
                    const project = self.services.library.function(.project_context)(self.services.project_info);
                    self.services.library.function(.project_display_name)(args[0].?, project);
                },
                .jobTitle => {
                    const value = self.provider.property("activeBuildVolumeDisplayName");
                    defer value.delete();
                    copyValue(MetaType.QString, args[0].?, value.constData().?);
                },
            }
        } else if (call == Call.WriteProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .projectUrl => self.setUrl(qt.QUrl{ .ptr = @ptrCast(args[0].?) }),
                .stagedProjectName => {
                    const value = qml.variant(MetaType.QString, args[0].?);
                    self.staged_name.delete();
                    self.staged_name = value;
                    self.emit(.stageProjectNameChanged);
                },
                else => {},
            }
        } else if (call == Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .startProjectTracking => {
                    self.enabled = true;
                    try self.reset();
                },
                .resetProjectTracking => try self.reset(),
                .resetBuildVolumeTracking => try self.resetVolume(qml.arg(i32, args, 1).*),
                .resetActiveBuildVolumeTracking => try self.resetVolume(self.activeIndex()),
                .resetProjectUrl => {
                    const empty = qt.QUrl.new();
                    defer empty.delete();
                    self.setUrl(empty);
                },
                .buildVolumeModified => try self.modified(qml.arg(i32, args, 1).*),
                .buildVolumesAdded => try self.added(qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*),
                .buildVolumesRemoved => try self.removed(qml.arg(i32, args, 1).*, qml.arg(i32, args, 2).*),
                .activeBuildVolumeIndexChanged => {
                    self.publish();
                    self.emit(.jobTitleChanged);
                },
                .projectNameChanged => {
                    self.publish();
                    self.emit(.projectDisplayNameChanged);
                },
                else => {},
            }
        }
    }

    fn emit(self: *Tracker, method: Method) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(method), &args);
    }

    fn activeIndex(self: *Tracker) i32 {
        const value = self.provider.property("activeBuildVolumeIndex");
        defer value.delete();
        return value.toInt();
    }

    fn volumeCount(self: *Tracker) i32 {
        const value = self.provider.property("buildVolumeCount");
        defer value.delete();
        return value.toInt();
    }

    fn currentName(self: *Tracker) []const u8 {
        const value = self.provider.property("projectName");
        defer value.delete();
        return value.toString(allocator);
    }

    fn volumeName(self: *Tracker, index: i32) []const u8 {
        const value = qt.QVariant.new24("");
        defer value.delete();
        const data = value.data().?;
        qt.QMetaType.destruct(MetaType.QString, data);
        self.services.library.function(.build_volume_name)(data, self.services.scene_manager, index);
        return value.toString(allocator);
    }

    fn snapshot(self: *Tracker, index: i32) !Record {
        const name = self.volumeName(index);
        errdefer allocator.free(name);
        const scene = try allocator.create(native.Scene);
        const current = self.services.library.function(.scene_for_volume)(self.services.scene_manager, index);
        self.services.library.function(.copy_core_scene)(scene, current);
        return .{ .name = name, .scene = scene, .empty = self.services.library.function(.core_scene_empty)(current) };
    }

    fn clearRecords(self: *Tracker) void {
        for (self.records.items) |record| record.deinit(self.services.library);
        self.records.deinit(allocator);
        self.records = .empty;
    }

    fn reset(self: *Tracker) !void {
        var records: std.ArrayList(Record) = .empty;
        errdefer {
            for (records.items) |record| record.deinit(self.services.library);
            records.deinit(allocator);
        }
        const count = self.volumeCount();
        if (count < 0) return error.InvalidBuildVolumeCount;
        try records.ensureTotalCapacity(allocator, @intCast(count));
        for (0..@intCast(count)) |index| records.appendAssumeCapacity(try self.snapshot(@intCast(index)));
        const name = self.currentName();
        self.clearRecords();
        self.records = records;
        allocator.free(self.project_name);
        self.project_name = name;
        self.structural_dirty = false;
        const previous = self.status;
        self.publish();
        // Upstream publishes both project flags on every full reset.
        if (previous.dirty == self.status.dirty) self.emit(.isProjectDirtyChanged);
        if (previous.empty == self.status.empty) self.emit(.isProjectEmptyChanged);
    }

    fn resetVolume(self: *Tracker, index: i32) !void {
        if (!self.valid(index)) return;
        const record = try self.snapshot(index);
        self.records.items[@intCast(index)].deinit(self.services.library);
        self.records.items[@intCast(index)] = record;
        // Preserve an unsaved project name and structural edits on partial saves.
        self.publish();
    }

    fn valid(self: *Tracker, index: i32) bool {
        return self.enabled and index >= 0 and index < self.records.items.len;
    }

    fn modified(self: *Tracker, index: i32) !void {
        if (!self.valid(index)) return;
        const record = &self.records.items[@intCast(index)];
        const name = self.volumeName(index);
        defer allocator.free(name);
        const current = self.services.library.function(.scene_for_volume)(self.services.scene_manager, index);
        record.dirty = !std.mem.eql(u8, record.name, name) or !self.services.library.function(.core_scene_equal)(record.scene, current);
        record.empty = self.services.library.function(.core_scene_empty)(current);
        self.publish();
    }

    fn added(self: *Tracker, start: i32, count: i32) !void {
        if (!self.enabled or start < 0 or count <= 0 or start > self.records.items.len) return;
        if (@as(i64, start) + count > self.volumeCount()) return error.InvalidBuildVolumeRange;
        try self.records.ensureUnusedCapacity(allocator, @intCast(count));
        for (0..@intCast(count)) |offset| {
            const index: i32 = start + @as(i32, @intCast(offset));
            var record = try self.snapshot(index);
            record.dirty = !record.empty;
            self.records.insertAssumeCapacity(@intCast(index), record);
        }
        self.structural_dirty = true;
        self.publish();
        self.emit(.jobTitleChanged);
    }

    fn removed(self: *Tracker, start: i32, count: i32) !void {
        if (!self.enabled or start < 0 or count <= 0) return;
        if (@as(i64, start) + count > self.records.items.len) return error.InvalidBuildVolumeRange;
        for (0..@intCast(count)) |_| {
            const record = self.records.orderedRemove(@intCast(start));
            record.deinit(self.services.library);
        }
        self.structural_dirty = true;
        self.publish();
        self.emit(.jobTitleChanged);
    }

    fn publish(self: *Tracker) void {
        var next: Status = .{};
        const name = self.currentName();
        defer allocator.free(name);
        next.dirty = self.structural_dirty or !std.mem.eql(u8, self.project_name, name);
        for (self.records.items) |record| {
            next.dirty = next.dirty or record.dirty;
            next.empty = next.empty and record.empty;
        }
        if (self.enabled) {
            const active = self.activeIndex();
            if (self.valid(active)) {
                const record = self.records.items[@intCast(active)];
                next.active_dirty = record.dirty;
                next.active_empty = record.empty;
            }
        }
        const previous = self.status;
        self.status = next;
        if (previous.dirty != next.dirty) self.emit(.isProjectDirtyChanged);
        if (previous.empty != next.empty) self.emit(.isProjectEmptyChanged);
        if (previous.active_dirty != next.active_dirty) self.emit(.isActiveBuildVolumeDirtyChanged);
        if (previous.active_empty != next.active_empty) self.emit(.isActiveBuildVolumeEmptyChanged);
    }

    fn setUrl(self: *Tracker, value: qt.QUrl) void {
        const was_empty = self.url.isEmpty();
        const copy = qt.QUrl.new2(value);
        defer copy.delete();
        self.url.swap(copy);
        self.emit(.projectUrlChanged);
        if (was_empty != self.url.isEmpty()) self.emit(.hasProjectUrlChanged);
    }
};

fn copyValue(type_id: i32, destination: *anyopaque, source: *const anyopaque) void {
    qt.QMetaType.destruct(type_id, destination);
    _ = qt.QMetaType.construct(type_id, destination, source);
}
