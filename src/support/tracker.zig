//! Desktop support choices, with the SDK's per-build-volume override storage.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const native = @import("native.zig");
const relay = @import("../qt/relay.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Tracker);
const Call = qt.qobjectdefs_enums.Call;
const Signal = enum(i32) { defaultKnobsChanged, supportSettingsChanged, differsFromDefaultsChanged };
const Field = enum(i32) { defaultKnobs, supportSettings, differsFromDefaults, isAnyTouchpointGeneratorEnabled, isInternalSupportsEnabled, isOnBuildPlatform, touchpointSize_mm, pointSizeGeneralWarningThreshold };
const Method = enum(i32) { setSupportSettings = 3, qml_reset, qml_resetAffectedKnobs, qml_loadSettingsFromModel };
const provider_type = "knobs::SupportSettingsProvider*";

/// Borrowed until the next tracker update; consumers retaining it must copy.
pub fn settings(object: qt.QObject) qt.QObject {
    return Object.from(object).current;
}
pub fn defaults(object: qt.QObject) qt.QObject {
    return Object.from(object).baseline;
}
pub fn setSettings(object: qt.QObject, value: qt.QObject) !void {
    try Object.from(object).set(value);
}

pub fn createSingleton() !qt.QObject {
    // QML registration installs the provider's pointer type. Native snapshots
    // also need its value descriptor for copy, equality and destruction.
    const library = try native_context.library();
    if (abi.preform_register_meta_type(library.pointer(*const anyopaque, registry.objects.support_provider.meta_type)) <= 0)
        return error.NativeSupportProviderRegistrationFailed;
    // Register the model-support argument before Qt caches the method types.
    if (abi.preform_register_meta_type(library.pointer(*const anyopaque, registry.objects.qml_supports.pointer_meta_type)) <= 0)
        return error.NativeModelSupportsRegistrationFailed;
    try Object.registerUncreatable("LibPreForm.Native", "SupportSettingsTrackerObject");
    try Object.alias("LibPreForm", "SupportSettingsTracker");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "SupportSettingsTracker", @ptrCast(object.ptr), null) < 0)
        return error.SupportTrackerRegistrationFailed;
    return object;
}

const Tracker = struct {
    pub const qt_class_name = "PreForm::LibPreForm::SupportSettingsTracker";
    object: qt.QObject,
    baseline: qt.QObject,
    current: qt.QObject,
    volume_id: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const method = builder.addSignal(@tagName(signal) ++ "()");
            method.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const signature = @tagName(method) ++ switch (method) {
                .setSupportSettings => "(" ++ provider_type ++ ")",
                .qml_reset => "()",
                .qml_resetAffectedKnobs => "(QVariantList," ++ provider_type ++ ")",
                .qml_loadSettingsFromModel => "(PreForm::Core::QmlSupports*)",
            };
            const descriptor = builder.addMethod2(signature, "void");
            switch (method) {
                .setSupportSettings => descriptor.setParameterNames(allocator, &.{"supportSettings"}),
                .qml_resetAffectedKnobs => descriptor.setParameterNames(allocator, &.{ "affectedKnobs", "baselineKnobs" }),
                .qml_loadSettingsFromModel => descriptor.setParameterNames(allocator, &.{"supports"}),
                .qml_reset => {},
            }
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const signal: Signal = switch (field) {
                .defaultKnobs => .defaultKnobsChanged,
                .differsFromDefaults => .differsFromDefaultsChanged,
                else => .supportSettingsChanged,
            };
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .defaultKnobs, .supportSettings => provider_type,
                .touchpointSize_mm, .pointSizeGeneralWarningThreshold => "double",
                else => "bool",
            }, @intFromEnum(signal));
            descriptor.setReadable(true);
            descriptor.setWritable(field == .defaultKnobs or field == .supportSettings);
            descriptor.setStdCppSet(field == .supportSettings);
            descriptor.setEnumOrFlag(field == .defaultKnobs or field == .supportSettings);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Tracker {
        const baseline = try native.empty();
        errdefer baseline.delete();
        const current = try native.copy(baseline);
        errdefer current.delete();
        const self = try allocator.create(Tracker);
        self.* = .{ .object = object, .baseline = baseline, .current = current, .volume_id = qt.QVariant.new24("") };
        return self;
    }
    pub fn ready(self: *Tracker) !void {
        // The original installs these relays before any UI listeners. Qt then
        // emits the derived notification before later source-signal listeners.
        inline for (.{ "2defaultKnobsChanged()", "2supportSettingsChanged()" }) |signal| {
            const connection = qt.QObject.connect(self.object, signal, self.object, "2differsFromDefaultsChanged()");
            connection.delete();
        }
        const configured = try native_context.get();
        inline for (.{ "activeKnobs", "activeBuildVolumeIndex" }) |property| {
            if (!relay.onPropertyChange(configured.project_info, property, self.object, self, "SupportSettingsTracker", refresh))
                return error.SupportTrackerSourceConnectionFailed;
        }
        try self.refresh();
    }
    pub fn deinit(self: *Tracker) void {
        self.baseline.delete();
        self.current.delete();
        self.volume_id.delete();
        allocator.destroy(self);
    }
    fn refresh(self: *Tracker) !void {
        const info = qt.QObject{ .ptr = @ptrCast((try native_context.get()).project_info) };
        const material = try native.child(info, "activeKnobs");
        const baseline = try native.fromMaterial(material);
        defer baseline.delete();
        try self.setBaseline(baseline);
    }
    fn emit(self: *Tracker, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn setBaseline(self: *Tracker, value: qt.QObject) !void {
        const source = try native.volume();
        defer source.deinit();
        const old_id = self.volume_id.toString(allocator);
        defer allocator.free(old_id);
        const next_id = source.id.toString(allocator);
        defer allocator.free(next_id);
        const volume_changed = !std.mem.eql(u8, old_id, next_id);
        const baseline_changed = !try native.equal(self.baseline, value);
        const baseline = try native.copy(value);
        self.volume_id.operatorAssign(source.id);
        self.baseline.delete();
        self.baseline = baseline;
        if (baseline_changed) self.emit(.defaultKnobsChanged);
        const expected = source.settings orelse self.baseline;
        if (volume_changed or !try native.equal(expected, self.current)) {
            try self.replace(expected);
        } else if (baseline_changed) {
            try self.replace(self.baseline);
            try native.store(self.volume_id, null);
        }
    }
    fn replace(self: *Tracker, value: qt.QObject) !void {
        if (try native.equal(self.current, value)) return;
        const current = try native.copy(value);
        self.current.delete();
        self.current = current;
        self.emit(.supportSettingsChanged);
    }
    fn set(self: *Tracker, value: qt.QObject) !void {
        if (try native.equal(self.current, value)) return;
        const current = try native.copy(value);
        self.current.delete();
        self.current = current;
        try native.store(self.volume_id, self.current);
        self.emit(.supportSettingsChanged);
    }
    fn reset(self: *Tracker) !void {
        try self.replace(self.baseline);
        try native.store(self.volume_id, null);
    }
    pub fn dispatch(self: *Tracker, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .defaultKnobs, .supportSettings => if (qml.result(?*anyopaque, args)) |result| {
                    const object = try native.copy(if (index == @intFromEnum(Field.defaultKnobs)) self.baseline else self.current);
                    qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                    result.* = @ptrCast(object.ptr);
                },
                .differsFromDefaults => if (qml.result(bool, args)) |result| {
                    result.* = !try native.equal(self.current, self.baseline);
                },
                .isAnyTouchpointGeneratorEnabled => if (qml.result(bool, args)) |result| {
                    result.* = try native.anyTouchpoints(self.current);
                },
                .isInternalSupportsEnabled => if (qml.result(bool, args)) |result| {
                    result.* = try native.internalSupports(self.current);
                },
                .isOnBuildPlatform => if (qml.result(bool, args)) |result| {
                    result.* = try native.onPlatform(self.current);
                },
                .touchpointSize_mm => if (qml.result(f64, args)) |result| {
                    result.* = try native.pointSize(self.current);
                },
                .pointSizeGeneralWarningThreshold => if (qml.result(f64, args)) |result| {
                    result.* = try native.warningThreshold(self.current);
                },
            }
        } else if (call == Call.WriteProperty) {
            const object = qt.QObject{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 0).* orelse return error.ExpectedNativeSupportProvider) };
            switch (@as(Field, @enumFromInt(index))) {
                .defaultKnobs => try self.setBaseline(object),
                .supportSettings => try self.set(object),
                else => unreachable,
            }
        } else if (call == Call.InvokeMetaMethod) {
            if (index < std.enums.values(Signal).len) {
                self.emit(@enumFromInt(index));
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .setSupportSettings => try self.set(.{ .ptr = @ptrCast(qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedNativeSupportProvider) }),
                .qml_reset => try self.reset(),
                .qml_resetAffectedKnobs => {
                    const baseline = qml.arg(?*anyopaque, args, 2).*;
                    if (try native.resetFields(self.current, args[1].?, if (baseline) |value| qt.QObject{ .ptr = @ptrCast(value) } else null)) |value| {
                        defer value.delete();
                        try self.set(value);
                    }
                },
                .qml_loadSettingsFromModel => if (qml.arg(?*anyopaque, args, 1).*) |source| {
                    const value = try native.fromModel(.{ .ptr = @ptrCast(source) });
                    defer value.delete();
                    try self.set(value);
                },
            }
        }
    }
};
