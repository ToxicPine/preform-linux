//! Desktop cache policy driven by the SDK's own scene diffs and manual edits.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const relay = @import("../qt/relay.zig");
const native = @import("../native/abi.zig");
const native_context = @import("../native/context.zig");
const cache = @import("cache.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(CacheUpdateController);
const ReceiverObject = qml.Object(CacheNotifications);
const FactoryObject = qml.Object(CacheControllerFactory);
const diff_signal = "haveSceneDiff(PreForm::Core::SceneDiff*,int,bool)";
const contacts_signal = "modelTemporaryContactLocationsUpdated(PreForm::Core::ModelId)";
const exit_signal = "manualSupportModeExited(PreForm::Core::ModelId)";

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm", "CacheUpdateController");
    try FactoryObject.registerUncreatable("LibPreForm.Native", "CacheUpdateControllerFactoryObject");
    const object = try FactoryObject.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "CacheUpdateControllerFactory", @ptrCast(object.ptr), null) < 0)
        return error.CacheControllerFactoryRegistrationFailed;
    return object;
}

const CacheControllerFactory = struct {
    pub const qt_class_name = "Morpfer::CacheUpdateControllerFactory";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("create(QObject*)", "QObject*");
        method.setParameterNames(allocator, &.{"manualSupportModeManager"});
        method.delete();
    }
    pub fn init(_: qt.QObject) !*CacheControllerFactory {
        return allocator.create(CacheControllerFactory);
    }
    pub fn deinit(self: *CacheControllerFactory) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *CacheControllerFactory, call: i32, _: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const manager = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedManualSupportManager) };
        const object = try createController(manager);
        if (qml.result(?*anyopaque, args)) |result| result.* = @ptrCast(object.ptr) else object.delete();
    }
};

fn createController(manager: qt.QObject) !qt.QObject {
    if (!manager.inherits("PreForm::ManualSupportMode::Manager")) return error.ExpectedManualSupportManager;
    const context = try native_context.get();
    const project = qt.QObject{ .ptr = @ptrCast(context.project_info) };
    // Preserve the SDK typedef spellings in our private receiver metadata.
    try registerArgumentAlias(project, diff_signal, "PreForm::Core::SceneDiff*");
    try registerArgumentAlias(manager, contacts_signal, "PreForm::Core::ModelId");
    try ReceiverObject.registerUncreatable("LibPreForm.Native", "CacheNotifications");
    const object = try Object.create(manager);
    errdefer object.delete();
    const self = Object.from(object);
    self.caches = try cache.Caches.open(context.library);
    self.project = project;
    self.manager = manager;
    self.receiver = try ReceiverObject.create(object);
    ReceiverObject.from(self.receiver.?).controller = self;
    try connectNotification(project, diff_signal, self.receiver.?, "sceneDiff(PreForm::Core::SceneDiff*,int,bool)");
    try connectNotification(manager, contacts_signal, self.receiver.?, "manualContacts(PreForm::Core::ModelId)");
    try connectNotification(manager, exit_signal, self.receiver.?, "manualExit(PreForm::Core::ModelId)");
    if (!relay.onPropertyChange(project, "scene", object, self, "CacheUpdateController", CacheUpdateController.retainScene) or
        !relay.onPropertyChange(project, "activeKnobs", object, self, "CacheUpdateController", CacheUpdateController.retainSettings) or
        !relay.onSignal(self.caches.?.minima, "supportednessShadingVisibilityChanged()", object, self, "CacheUpdateController", CacheUpdateController.supportednessVisibilityChanged) or
        !relay.onSignal(self.caches.?.minima, "visibilityChanged()", object, self, "CacheUpdateController", CacheUpdateController.minimaVisibilityChanged) or
        !relay.onSignal(self.caches.?.neediness, "enabledChanged()", object, self, "CacheUpdateController", CacheUpdateController.needinessEnabledChanged))
        return error.CacheControllerConnectionFailed;
    try self.retainScene();
    try self.retainSettings();
    return object;
}

fn registerArgumentAlias(sender: qt.QObject, signature: [:0]const u8, name: []const u8) !void {
    const index = sender.metaObject().indexOfSignal(signature);
    if (index < 0) return error.CacheControllerSignalUnavailable;
    const signal = sender.metaObject().method(index);
    defer signal.delete();
    const argument_type = signal.parameterMetaType(0);
    defer argument_type.delete();
    if (!argument_type.isValid()) return error.CacheControllerArgumentTypeUnavailable;
    qt.QMetaType.registerNormalizedTypedef(name, argument_type);
}

fn connectNotification(sender: qt.QObject, signature: [:0]const u8, receiver: qt.QObject, slot: [:0]const u8) !void {
    const signal_index = sender.metaObject().indexOfSignal(signature);
    const slot_index = receiver.metaObject().indexOfMethod(slot);
    if (signal_index < 0 or slot_index < 0) return error.CacheControllerMethodUnavailable;
    const signal = sender.metaObject().method(signal_index);
    defer signal.delete();
    const method = receiver.metaObject().method(slot_index);
    defer method.delete();
    const connection = qt.QObject.connect2(sender, signal, receiver, method);
    defer connection.delete();
    if (!abi.connectionIsValid(connection)) return error.CacheControllerConnectionFailed;
}

/// The public desktop contract has no properties and one collision signal.
/// Argument-bearing native notifications belong to a separate private QObject.
const CacheUpdateController = struct {
    pub const qt_class_name = "PreForm::LibPreForm::CacheUpdateController";
    object: qt.QObject,
    caches: ?cache.Caches = null,
    project: qt.QObject = .{ .ptr = null },
    manager: qt.QObject = .{ .ptr = null },
    receiver: ?qt.QObject = null,
    scene: ?qt.QObject = null,
    settings: ?cache.SettingsSnapshot = null,
    shade_platform: ?bool = null,
    galvo_assignment: ?bool = null,
    pending_manual: ModelIds = .{},

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("computeCollisionsRequested()");
        signal.delete();
    }
    pub fn init(object: qt.QObject) !*CacheUpdateController {
        const self = try allocator.create(CacheUpdateController);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *CacheUpdateController) void {
        // Disconnect argument-bearing slots before releasing their receiver.
        if (self.receiver) |receiver| receiver.delete();
        if (self.scene) |scene| scene.delete();
        if (self.settings) |settings| settings.deinit();
        self.pending_manual.deinit();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *CacheUpdateController, call: i32, _: i32, _: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) self.requestCollisions();
    }
    fn requestCollisions(self: *CacheUpdateController) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    fn retainScene(self: *CacheUpdateController) !void {
        const source = try abi.objectProperty(self.project, "scene");
        if (!source.inherits("PreForm::Core::QmlScene")) return error.ExpectedViewportScene;
        if (self.scene) |previous| {
            if (native.coreScene(@ptrCast(previous.ptr)) == native.coreScene(@ptrCast(source.ptr))) return;
        }
        const snapshot = try self.caches.?.copyScene(source);
        if (self.scene) |previous| previous.delete();
        self.scene = snapshot;
    }
    fn retainSettings(self: *CacheUpdateController) !void {
        const source = abi.preform_object_property(@ptrCast(self.project.ptr), "activeKnobs");
        const snapshot = if (source) |pointer| try cache.SettingsSnapshot.copy(.{ .ptr = @ptrCast(pointer) }) else null;
        const flags: struct { shade_platform: ?bool = null, galvo_assignment: ?bool = null } = blk: {
            errdefer if (snapshot) |value| value.deinit();
            break :blk if (snapshot) |value| .{
                .shade_platform = try knobFlag(value.object, "uI", "showRedShadingForModelsOnBuildPlatform"),
                .galvo_assignment = try knobFlag(value.object, "daguerre_Print", "senior_modelGalvoAssignment_enabled"),
            } else .{};
        };
        const first_settings = self.settings == null and snapshot != null;
        const policy_changed = self.galvo_assignment != null and flags.galvo_assignment != null and self.galvo_assignment.? != flags.galvo_assignment.?;
        if (self.settings) |previous| previous.deinit();
        self.settings = snapshot;
        self.shade_platform = flags.shade_platform;
        self.galvo_assignment = flags.galvo_assignment;
        // From this point the controller owns snapshot, including on failure.
        if (first_settings) {
            var ids = try self.sceneModels();
            defer ids.deinit();
            try self.voxelizeModels(&ids);
            try self.analyzeModels(&ids, .scene);
            try self.refresh();
        } else if (policy_changed) {
            var ids = try self.sceneModels();
            defer ids.deinit();
            try self.refreshModels(&ids, .scene);
        }
    }
    fn sceneModels(self: *CacheUpdateController) !ModelIds {
        const scene = self.scene orelse return .{};
        // These private snapshots have no JS wrapper. Use Core::Scene's native
        // identifiers instead of QmlScene getters that require qjsEngine(this).
        const values = try self.caches.?.modelIds(scene);
        defer values.delete();
        return ModelIds.fromVariant(values);
    }
    fn refresh(self: *CacheUpdateController) !void {
        if (self.scene) |scene| try self.caches.?.refreshScene(scene);
    }
    fn voxelizeModels(self: *CacheUpdateController, ids: *const ModelIds) !void {
        const scene = self.scene orelse return;
        const settings = self.settings orelse return;
        var values = ids.values.valueIterator();
        while (values.next()) |id| try self.caches.?.voxelize(scene, id.*, settings.object);
    }
    const AnalysisSource = enum { scene, manual, current };
    fn analyzeModels(self: *CacheUpdateController, ids: *const ModelIds, source: AnalysisSource) !void {
        try self.requestMinima(ids);
        try self.requestShading(ids, source);
    }
    fn requestMinima(self: *CacheUpdateController, ids: *const ModelIds) !void {
        if (!try minimaEnabled(self.caches.?.minima)) return;
        const scene = self.scene orelse return;
        const settings = self.settings orelse return;
        var values = ids.values.valueIterator();
        while (values.next()) |id| try self.caches.?.requestMinima(scene, id.*, settings.object, self.manager);
    }
    fn requestShading(self: *CacheUpdateController, ids: *const ModelIds, source: AnalysisSource) !void {
        const scene = self.scene orelse return;
        const caches = self.caches.?;
        const shading_enabled = try boolean(caches.minima, "supportednessShadingVisibility") and try caches.usesNeediness(scene);
        if (!shading_enabled) return;
        var values = ids.values.valueIterator();
        while (values.next()) |id| {
            const manual = source == .manual or (source == .current and try caches.hasManualEdits(self.manager, id.*));
            if (manual) {
                try caches.requestManualNeediness(scene, id.*, self.manager);
            } else if (self.settings != null) {
                try caches.requestNeediness(scene, id.*, self.shade_platform orelse true);
            }
        }
    }
    fn refreshModels(self: *CacheUpdateController, ids: *const ModelIds, source: AnalysisSource) !void {
        var values = ids.values.valueIterator();
        while (values.next()) |id| {
            if (source == .manual) try self.pending_manual.insert(id.*);
            try self.caches.?.resetAnalysis(id.*, source == .manual);
        }
        try self.analyzeModels(ids, source);
        try self.refresh();
    }
    fn supportednessVisibilityChanged(self: *CacheUpdateController) !void {
        var ids = try self.sceneModels();
        defer ids.deinit();
        if (try boolean(self.caches.?.minima, "supportednessShadingVisibility")) {
            try self.requestShading(&ids, .current);
        } else {
            const list = try ids.variantList();
            defer list.delete();
            try self.caches.?.stopNeediness(list);
        }
    }
    fn minimaVisibilityChanged(self: *CacheUpdateController) !void {
        if (!try minimaEnabled(self.caches.?.minima)) return;
        var ids = try self.sceneModels();
        defer ids.deinit();
        try self.requestMinima(&ids);
    }
    fn needinessEnabledChanged(self: *CacheUpdateController) !void {
        if (!try boolean(self.caches.?.neediness, "enabled")) return;
        var ids = try self.sceneModels();
        defer ids.deinit();
        try self.requestShading(&ids, .current);
    }
    fn applyDiff(self: *CacheUpdateController, diff: qt.QObject, active: bool) !void {
        var outdated = try ModelIds.fromProperty(diff, "printabilityOutdatedModelIds");
        defer outdated.deinit();
        var modified = try ModelIds.fromProperty(diff, "modifiedSupportsModelIds");
        defer modified.deinit();
        var deleted = try ModelIds.fromProperty(diff, "deletedModelIds");
        defer deleted.deinit();
        inline for (.{ .{ &outdated, true }, .{ &modified, false }, .{ &deleted, true } }) |group| {
            var values = group[0].values.valueIterator();
            while (values.next()) |id| try self.caches.?.evict(id.*, group[1]);
        }
        if (!active) return;
        const scene = self.scene orelse return;
        var values = modified.values.valueIterator();
        while (values.next()) |id| try self.caches.?.copySupportDiagnostics(scene, id.*);
        var added = try ModelIds.fromProperty(diff, "addedModelIds");
        defer added.deinit();
        try self.voxelizeModels(&added);
        try self.voxelizeModels(&outdated);
        try added.include(&outdated);
        try added.include(&modified);
        try self.analyzeModels(&added, .scene);
        var manipulated = try ModelIds.fromProperty(diff, "manipulatedModelIds");
        defer manipulated.deinit();
        if (manipulated.values.count() != 0 or deleted.values.count() != 0 or
            try boolean(diff, "printScaleCorrectionChanged") or try boolean(diff, "visibleModelsChanged")) self.requestCollisions();
        try self.refresh();
    }
    fn manualContactsChanged(self: *CacheUpdateController, identifier: qt.QVariant) !void {
        var ids: ModelIds = .{};
        defer ids.deinit();
        try ids.insert(identifier);
        try self.refreshModels(&ids, .manual);
    }
    fn manualModeExited(self: *CacheUpdateController, identifier: qt.QVariant) !void {
        if (!try self.pending_manual.remove(identifier)) return;
        var ids: ModelIds = .{};
        defer ids.deinit();
        try ids.insert(identifier);
        try self.refreshModels(&ids, .scene);
    }
};

const CacheNotifications = struct {
    pub const qt_class_name = "Morpfer::CacheNotifications";
    const Notification = enum(i32) {
        scene_diff,
        manual_contacts,
        manual_exit,

        fn signature(self: Notification) [:0]const u8 {
            return switch (self) {
                .scene_diff => "sceneDiff(PreForm::Core::SceneDiff*,int,bool)",
                .manual_contacts => "manualContacts(PreForm::Core::ModelId)",
                .manual_exit => "manualExit(PreForm::Core::ModelId)",
            };
        }
    };
    controller: ?*CacheUpdateController = null,
    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        inline for (.{ Notification.manual_contacts, Notification.manual_exit }) |method| {
            if (!abi.preform_set_method_argument_name(@ptrCast(meta.ptr), @intFromEnum(method), 0, "PreForm::Core::ModelId"))
                return error.CacheModelIdArgumentRegistrationFailed;
        }
    }
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Notification)) |notification| {
            const slot = builder.addSlot(notification.signature());
            slot.delete();
        }
    }
    pub fn init(_: qt.QObject) !*CacheNotifications {
        const self = try allocator.create(CacheNotifications);
        self.* = .{};
        return self;
    }
    pub fn deinit(self: *CacheNotifications) void {
        allocator.destroy(self);
    }
    pub fn dispatch(self: *CacheNotifications, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const controller = self.controller orelse return error.CacheControllerReceiverUnavailable;
        const notification = std.enums.fromInt(Notification, index) orelse return error.UnexpectedCacheNotification;
        switch (notification) {
            .scene_diff => {
                const diff = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedSceneDiff) };
                try controller.applyDiff(diff, qml.arg(bool, args, 3).*);
            },
            .manual_contacts, .manual_exit => {
                const identifier = qml.variant(qt.qmetatype_enums.Type.QUuid, args[1].?);
                defer identifier.delete();
                if (notification == .manual_contacts) try controller.manualContactsChanged(identifier) else try controller.manualModeExited(identifier);
            },
        }
    }
};

fn minimaEnabled(minima: qt.QObject) !bool {
    return try boolean(minima, "enabledFromUi") and try boolean(minima, "enabledForMachineType");
}

fn boolean(object: qt.QObject, name: [:0]const u8) !bool {
    const value = object.property(name);
    defer value.delete();
    if (value.typeId() != qt.qmetatype_enums.Type.Bool) return error.ExpectedCacheBoolean;
    return value.toBool();
}
fn knobFlag(provider: qt.QObject, group_name: [:0]const u8, name: [:0]const u8) !?bool {
    const group = abi.preform_object_property(@ptrCast(provider.ptr), group_name) orelse return null;
    const value = (qt.QObject{ .ptr = @ptrCast(group) }).property(name);
    defer value.delete();
    if (!value.isValid()) return null;
    if (value.typeId() != qt.qmetatype_enums.Type.Bool) return error.ExpectedViewportKnobFlag;
    return value.toBool();
}

/// Owning UUID values, detached from live Qt sequence wrappers during a signal.
const ModelIds = struct {
    values: std.AutoHashMapUnmanaged([16]u8, qt.QVariant) = .{},
    fn key(value: qt.QVariant) ![16]u8 {
        const uuid = value.toUuid();
        defer uuid.delete();
        if (uuid.isNull()) return error.ExpectedModelId;
        const bytes = uuid.toRfc4122(allocator);
        defer allocator.free(bytes);
        if (bytes.len != 16) return error.ExpectedModelId;
        return bytes[0..16].*;
    }
    fn deinit(self: *ModelIds) void {
        var values = self.values.valueIterator();
        while (values.next()) |value| value.delete();
        self.values.deinit(allocator);
    }
    fn fromProperty(object: qt.QObject, name: [:0]const u8) !ModelIds {
        const property = object.property(name);
        defer property.delete();
        if (!property.isValid()) return error.ExpectedModelIds;
        return fromVariant(property);
    }
    fn fromVariant(property: qt.QVariant) !ModelIds {
        const list = property.toList(allocator);
        defer {
            for (list) |value| value.delete();
            allocator.free(list);
        }
        var result: ModelIds = .{};
        errdefer result.deinit();
        for (list) |value| try result.insert(value);
        return result;
    }
    fn insert(self: *ModelIds, value: qt.QVariant) !void {
        const entry = try self.values.getOrPut(allocator, try key(value));
        if (!entry.found_existing) entry.value_ptr.* = qt.QVariant.new3(value);
    }
    fn remove(self: *ModelIds, value: qt.QVariant) !bool {
        if (self.values.fetchRemove(try key(value))) |entry| {
            entry.value.delete();
            return true;
        }
        return false;
    }
    fn include(self: *ModelIds, other: *const ModelIds) !void {
        var values = other.values.valueIterator();
        while (values.next()) |value| try self.insert(value.*);
    }
    fn variantList(self: *const ModelIds) !qt.QVariant {
        const values = try allocator.alloc(qt.QVariant, self.values.count());
        defer allocator.free(values);
        var iterator = self.values.valueIterator();
        for (values) |*value| value.* = iterator.next().?.*;
        return qt.QVariant.new20(values);
    }
};
