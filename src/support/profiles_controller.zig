//! Desktop saved-profile selection over the SDK's native FAS implementation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const registry = @import("server_registry");
const Shared = @import("../native/shared.zig").Shared;
const profile = @import("profile.zig");
const native = @import("native.zig");
const tracker = @import("tracker.zig");
const storage = @import("profiles_store.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Call = qt.qobjectdefs_enums.Call;
const Type = qt.qmetatype_enums.Type;
const Signal = enum(i32) { selectionKnobsChanged, selectedProfileChanged, differsFromSelectionChanged, profilesChanged };
const Field = enum(i32) { profiles, selectionKnobs, selectedProfileId, differsFromSelection, profilesAvailable };
const Method = enum(i32) { qml_saveCurrentAsProfile = 4, qml_applyProfile, qml_updateProfile, qml_renameProfile, qml_deleteProfile, qml_selectDefault, qml_resetToSelection };

pub fn createSingleton(settings_tracker: qt.QObject) !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "SupportProfilesControllerObject");
    try Object.alias("LibPreForm", "SupportProfilesController");
    const object = try Object.create(null);
    errdefer object.delete();
    try Object.from(object).configure(settings_tracker);
    if (abi.preform_register_native_singleton("LibPreForm.Native", "SupportProfilesController", @ptrCast(object.ptr), null) < 0)
        return error.SupportProfilesControllerRegistrationFailed;
    return object;
}

const Controller = struct {
    pub const qt_class_name = "PreForm::LibPreForm::SupportProfilesController";
    object: qt.QObject,
    settings_tracker: ?qt.QObject = null,
    store: ?storage.Store = null,
    selected_id: []const u8 = "",
    selection: ?qt.QObject = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ switch (method) {
                .qml_saveCurrentAsProfile, .qml_renameProfile => "(QString,QString)",
                .qml_selectDefault, .qml_resetToSelection => "()",
                else => "(QString)",
            }, switch (method) {
                .qml_saveCurrentAsProfile => "QString",
                .qml_selectDefault, .qml_resetToSelection => "void",
                else => "bool",
            });
            switch (method) {
                .qml_saveCurrentAsProfile => descriptor.setParameterNames(allocator, &.{ "name", "description" }),
                .qml_renameProfile => descriptor.setParameterNames(allocator, &.{ "id", "newName" }),
                .qml_selectDefault, .qml_resetToSelection => {},
                else => descriptor.setParameterNames(allocator, &.{"id"}),
            }
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .profiles => "QVariantList",
                .selectionKnobs => "knobs::SupportSettingsProvider*",
                .selectedProfileId => "QString",
                else => "bool",
            }, switch (field) {
                .profiles => @intFromEnum(Signal.profilesChanged),
                .selectionKnobs => @intFromEnum(Signal.selectionKnobsChanged),
                .selectedProfileId => @intFromEnum(Signal.selectedProfileChanged),
                .differsFromSelection => @intFromEnum(Signal.differsFromSelectionChanged),
                .profilesAvailable => -1,
            });
            descriptor.setReadable(true);
            descriptor.setWritable(false);
            descriptor.setEnumOrFlag(field == .profiles or field == .selectionKnobs);
            descriptor.setConstant(field == .profilesAvailable);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        if (self.store) |*store| store.deinit();
        if (self.selection) |value| value.delete();
        if (self.selected_id.len != 0) allocator.free(self.selected_id);
        allocator.destroy(self);
    }
    fn configure(self: *Controller, settings_tracker: qt.QObject) !void {
        if (!settings_tracker.inherits("PreForm::LibPreForm::SupportSettingsTracker")) return error.ExpectedSupportSettingsTracker;
        self.settings_tracker = settings_tracker;
        const library = try native_context.library();
        var paths = try Shared.fromMetaType(library, registry.objects.paths, "PreForm::Common::Paths");
        defer paths.release(library);
        const filename = qt.QVariant.new24("supportProfiles.json");
        defer filename.delete();
        const directory = qt.QVariant.new24("SupportProfiles");
        defer directory.delete();
        const value = try qml.invoke(.{ .ptr = @ptrCast(paths.object.?) }, "dataFilename(QString,QString)", &.{ filename, directory });
        defer value.delete();
        const path = value.toString(allocator);
        defer allocator.free(path);
        self.store = storage.Store.open(path) catch |failure| unavailable: {
            if (failure == error.OutOfMemory or failure == error.NativeSupportProfileMetadataFailed) return failure;
            std.debug.print("{{\"event\":\"support_profile_registry_unavailable\",\"code\":\"{s}\"}}\n", .{@errorName(failure)});
            break :unavailable null;
        };
        if (!relay.onSignal(settings_tracker, "defaultKnobsChanged()", self.object, self, "SupportProfilesController", baselineChanged) or
            !relay.onSignal(settings_tracker, "supportSettingsChanged()", self.object, self, "SupportProfilesController", settingsChanged))
            return error.SupportProfilesControllerConnectionFailed;
    }
    fn tracked(self: *Controller) !qt.QObject {
        return self.settings_tracker orelse error.SupportProfilesControllerNotConfigured;
    }
    fn baseline(self: *Controller) !qt.QObject {
        return tracker.defaults(try self.tracked());
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn settingsChanged(self: *Controller) void {
        self.emit(.differsFromSelectionChanged);
    }
    fn baselineChanged(self: *Controller) void {
        self.clearSelection();
        self.emit(.selectionKnobsChanged);
        self.emit(.differsFromSelectionChanged);
    }
    fn clearSelection(self: *Controller) void {
        if (self.selected_id.len == 0 and self.selection == null) return;
        if (self.selection) |value| value.delete();
        self.selection = null;
        allocator.free(self.selected_id);
        self.selected_id = "";
        self.emit(.selectedProfileChanged);
        self.emit(.selectionKnobsChanged);
        self.emit(.differsFromSelectionChanged);
    }
    fn select(self: *Controller, id: []const u8, settings: qt.QObject) !void {
        const identifier = try allocator.dupe(u8, id);
        errdefer allocator.free(identifier);
        const selection = try native.copy(settings);
        const changed = !std.mem.eql(u8, self.selected_id, id);
        if (self.selected_id.len != 0) allocator.free(self.selected_id);
        if (self.selection) |value| value.delete();
        self.selected_id = identifier;
        self.selection = selection;
        if (changed) self.emit(.selectedProfileChanged);
        self.emit(.selectionKnobsChanged);
        self.emit(.differsFromSelectionChanged);
    }
    fn index(self: *Controller, text: []const u8) ?usize {
        const store = if (self.store) |*value| value else return null;
        const id = qt.QUuid.new6(text);
        defer id.delete();
        if (id.isNull()) return null;
        const canonical = id.toString(allocator);
        defer allocator.free(canonical);
        return store.find(canonical);
    }
    fn apply(self: *Controller, text: []const u8) !bool {
        const position = self.index(text) orelse return false;
        const entry = self.store.?.entries.items[position];
        const settings = try profile.restore(entry.text, try self.baseline()) orelse return false;
        defer settings.delete();
        try tracker.setSettings(try self.tracked(), settings);
        try self.select(entry.id, settings);
        return true;
    }
    fn capture(self: *Controller, id: ?[]const u8, name: []const u8, description: []const u8) !?[]const u8 {
        const store = if (self.store) |*value| value else return null;
        const current = try native.copy(tracker.settings(try self.tracked()));
        defer current.delete();
        const text = try profile.captureNamed(current, id, name, description, try self.baseline()) orelse return null;
        defer text.delete();
        const bytes = text.toString(allocator);
        defer allocator.free(bytes);
        const entry = if (id) |identifier|
            try store.entries.items[store.find(identifier) orelse return error.SupportProfileUpdateMissing].updated(bytes)
        else
            try storage.Entry.parse(bytes);
        var retained = false;
        defer if (!retained) entry.deinit();
        const identifier = try allocator.dupe(u8, entry.id);
        errdefer allocator.free(identifier);
        store.put(entry) catch |failure| {
            if (failure != error.SupportProfileStoreWriteFailed) return failure;
            allocator.free(identifier);
            return null;
        };
        retained = true;
        self.emit(.profilesChanged);
        // Keep the actual saved settings. Linux factory reduction normalizes
        // some private material values, which would otherwise make a freshly
        // saved profile appear modified before the user has edited anything.
        try self.select(identifier, current);
        return identifier;
    }
    fn update(self: *Controller, id: []const u8) !bool {
        const position = self.index(id) orelse return false;
        const entry = self.store.?.entries.items[position];
        const identifier = try self.capture(entry.id, entry.name, entry.description) orelse return false;
        allocator.free(identifier);
        return true;
    }
    fn rename(self: *Controller, id: []const u8, name: []const u8) !bool {
        const position = self.index(id) orelse return false;
        const store = &self.store.?;
        const entry = try store.entries.items[position].renamed(name);
        store.put(entry) catch |failure| {
            entry.deinit();
            if (failure == error.SupportProfileStoreWriteFailed) return false;
            return failure;
        };
        self.emit(.profilesChanged);
        return true;
    }
    fn remove(self: *Controller, id: []const u8) !bool {
        const position = self.index(id) orelse return false;
        const store = &self.store.?;
        const selected = std.mem.eql(u8, self.selected_id, store.entries.items[position].id);
        store.remove(position) catch |failure| {
            if (failure == error.SupportProfileStoreWriteFailed) return false;
            return failure;
        };
        if (selected) self.clearSelection();
        self.emit(.profilesChanged);
        return true;
    }
    fn reset(self: *Controller) !void {
        if (self.selected_id.len != 0 and try self.apply(self.selected_id)) return;
        const result = try qml.invoke(try self.tracked(), "qml_reset()", &.{});
        result.delete();
    }
    pub fn dispatch(self: *Controller, call: i32, index_value: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index_value))) {
                .profiles => {
                    var values: std.ArrayList(qt.QVariant) = .empty;
                    defer values.deinit(allocator);
                    if (self.store) |store| for (store.entries.items) |entry| try values.append(allocator, entry.metadata);
                    const value = qt.QVariant.new20(values.items);
                    defer value.delete();
                    try qml.store(args[0], Type.QVariantList, value);
                },
                .selectionKnobs => if (qml.result(?*anyopaque, args)) |result| {
                    const value = try native.copy(self.selection orelse try self.baseline());
                    qt.QJSEngine.setObjectOwnership(value, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                    result.* = @ptrCast(value.ptr);
                },
                .selectedProfileId => {
                    const value = qt.QVariant.new24(self.selected_id);
                    defer value.delete();
                    try qml.store(args[0], Type.QString, value);
                },
                .differsFromSelection => if (qml.result(bool, args)) |result| {
                    result.* = !try native.equal(tracker.settings(try self.tracked()), self.selection orelse try self.baseline());
                },
                .profilesAvailable => if (qml.result(bool, args)) |result| {
                    result.* = self.store != null;
                },
            }
        } else if (call == Call.InvokeMetaMethod and index_value >= @intFromEnum(Method.qml_saveCurrentAsProfile)) {
            const method: Method = @enumFromInt(index_value);
            if (method == .qml_selectDefault) {
                self.clearSelection();
                const result = try qml.invoke(try self.tracked(), "qml_reset()", &.{});
                result.delete();
                return;
            }
            if (method == .qml_resetToSelection) return self.reset();
            const first = argument(args, 1);
            defer allocator.free(first);
            if (method == .qml_saveCurrentAsProfile or method == .qml_renameProfile) {
                const second = argument(args, 2);
                defer allocator.free(second);
                if (method == .qml_saveCurrentAsProfile) {
                    const identifier = try self.capture(null, first, second);
                    defer if (identifier) |value| allocator.free(value);
                    const value = qt.QVariant.new24(identifier orelse "");
                    defer value.delete();
                    try qml.store(args[0], Type.QString, value);
                } else {
                    const succeeded = try self.rename(first, second);
                    if (qml.result(bool, args)) |result| result.* = succeeded;
                }
            } else {
                const succeeded = try switch (method) {
                    .qml_applyProfile => self.apply(first),
                    .qml_updateProfile => self.update(first),
                    .qml_deleteProfile => self.remove(first),
                    else => unreachable,
                };
                if (qml.result(bool, args)) |result| result.* = succeeded;
            }
        }
    }
};

fn argument(args: qml.Args, index: usize) []const u8 {
    const value = qml.variant(Type.QString, args[index].?);
    defer value.delete();
    return value.toString(allocator);
}
