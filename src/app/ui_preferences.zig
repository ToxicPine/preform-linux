//! Persist verified desktop preferences through Qt, sharing upstream keys.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Preferences);
const abi = @import("../qt/abi.zig");
const class_name = "PreForm::UI::UiPreferencesRegistry";
var detail_type: i32 = 0;
const Signal = enum(i32) {
    workspaceChanged,
    dynamicSceneRenderingEnabledChanged,
    dynamicDetailLevelChanged,
    hasSeenWorkspacePromptChanged,
    hasSeenLocalNetworkPermissionPromptChanged,
    loginScreenOnStartChanged,
    slaPrintDetailsOverlayExpandedModeChanged,
    slaPrintDetailsOverlayVolumeInExpandedModeChanged,
    slaPrintDetailsOverlayCostInExpandedModeChanged,
    slsPrintDetailsOverlayExpandedModeChanged,
    slsPrintDetailsOverlayPrintTimeExpandedModeChanged,
    slsPrintDetailsOverlayDensityExpandedModeChanged,
    slsPrintDetailsOverlayPowderInExpandedModeChanged,
    slsPrintDetailsOverlayCostInExpandedModeChanged,
    slideToDashboardAfterPrintNowChanged,
    alwaysFrameBuildVolumeWithViewerCubeChanged,
    allowModelsOutsideBuildChanged,
    showOrderPrintedPartsButtonChanged,
    singleBrushManualSupportControlsChanged,
    manualSupportHudVisibleChanged,
    manualSupportHudExpandedChanged,
    alwaysUpdateTimeEstimateWhileEditingChanged,
    autoHotReloadChanged,
    syncSupportSettingsWithSelectedModelChanged,
    autoSaveEnabledChanged,
    autoSaveIntervalMinutesChanged,
    embeddedServerAutoStartChanged,
    embeddedServerPortChanged,
    chordalToleranceUmChanged,
    angleToleranceDegChanged,
    isDarkModeChanged,
};
const MethodProperty = enum {
    workspace,
    hasSeenWorkspacePrompt,
    hasSeenLocalNetworkPermissionPrompt,
    loginScreenOnStart,
    slaPrintDetailsOverlayExpandedMode,
    slaPrintDetailsOverlayVolumeInExpandedMode,
    slaPrintDetailsOverlayCostInExpandedMode,
    slsPrintDetailsOverlayExpandedMode,
    slsPrintDetailsOverlayPrintTimeExpandedMode,
    slsPrintDetailsOverlayDensityExpandedMode,
    slsPrintDetailsOverlayPowderInExpandedMode,
    slsPrintDetailsOverlayCostInExpandedMode,
    slideToDashboardAfterPrintNow,
    alwaysFrameBuildVolumeWithViewerCube,
    allowModelsOutsideBuild,
    showOrderPrintedPartsButton,
    singleBrushManualSupportControls,
    manualSupportHudVisible,
    manualSupportHudExpanded,
    alwaysUpdateTimeEstimateWhileEditing,
    autoHotReload,
    syncSupportSettingsWithSelectedModel,
    autoSaveEnabled,
    autoSaveIntervalMinutes,
    embeddedServerAutoStart,
    embeddedServerPort,
    dynamicSceneRenderingEnabled,
    dynamicDetailLevel,
    chordalToleranceUm,
    angleToleranceDeg,
    isDarkMode,
};
const Call = qt.qobjectdefs_enums.Call;
const Value = union(enum) {
    boolean: bool,
    integer: i32,
    real: f64,

    fn typeName(comptime self: Value) [:0]const u8 {
        return switch (self) {
            .boolean => "bool",
            .integer => "int",
            .real => "double",
        };
    }
    fn variant(self: Value) qt.QVariant {
        return switch (self) {
            .boolean => |v| qt.QVariant.new8(v),
            .integer => |v| qt.QVariant.new4(v),
            .real => |v| qt.QVariant.new9(v),
        };
    }
    fn write(self: Value, args: qml.Args) void {
        if (args[0] == null) return;
        switch (self) {
            .boolean => |v| qml.arg(bool, args, 0).* = v,
            .integer => |v| qml.arg(i32, args, 0).* = v,
            .real => |v| qml.arg(f64, args, 0).* = v,
        }
    }
};
const Spec = struct {
    name: [:0]const u8,
    fallback: Value,
    getter: ?[:0]const u8 = null,
    setter: ?[:0]const u8 = null,
    toggle: ?[:0]const u8 = null,
    writable: bool = false,
    constant: bool = false,
    enum_type: ?[:0]const u8 = null,
    call_order: []const Action = &.{ .get, .set },

    fn typeName(comptime self: Spec) [:0]const u8 {
        return self.enum_type orelse self.fallback.typeName();
    }
};
// Defaults and key names are recovered from the pinned desktop getters.
const specs = [_]Spec{
    .{ .name = "hasSeenWorkspacePrompt", .fallback = .{ .boolean = false }, .getter = "hasSeenWorkspacePrompt", .setter = "setHasSeenWorkspacePrompt", .call_order = &.{ .set, .get } },
    .{ .name = "hasSeenLocalNetworkPermissionPrompt", .fallback = .{ .boolean = false }, .getter = "hasSeenLocalNetworkPermissionPrompt", .setter = "setHasSeenLocalNetworkPermissionPrompt", .call_order = &.{ .set, .get } },
    .{ .name = "slaPrintDetailsOverlayExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlaPrintDetailsOverlayInExpandedMode", .toggle = "toggleSlaPrintDetailsOverlayMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slaPrintDetailsOverlayVolumeInExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlaPrintDetailsOverlayVolumeInExpandedMode", .toggle = "toggleSlaPrintDetailsOverlayVolumeMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slaPrintDetailsOverlayCostInExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlaPrintDetailsOverlayCostInExpandedMode", .toggle = "toggleSlaPrintDetailsOverlayCostMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slsPrintDetailsOverlayExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlsPrintDetailsOverlayInExpandedMode", .toggle = "toggleSlsPrintDetailsOverlayMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slsPrintDetailsOverlayPrintTimeExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlsPrintDetailsOverlayPrintTimeInExpandedMode", .toggle = "toggleSlsPrintDetailsOverlayPrintTimeMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slsPrintDetailsOverlayDensityExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlsPrintDetailsOverlayDensityInExpandedMode", .toggle = "toggleSlsPrintDetailsOverlayDensityMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slsPrintDetailsOverlayPowderInExpandedMode", .fallback = .{ .boolean = true }, .getter = "getIsSlsPrintDetailsOverlayPowderInExpandedMode", .toggle = "toggleSlsPrintDetailsOverlayPowderMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "slsPrintDetailsOverlayCostInExpandedMode", .fallback = .{ .boolean = false }, .getter = "getIsSlsPrintDetailsOverlayCostInExpandedMode", .toggle = "toggleSlsPrintDetailsOverlayCostMode", .call_order = &.{ .toggle, .get } },
    .{ .name = "workspace", .fallback = .{ .integer = 0 }, .getter = "getWorkspace", .setter = "setWorkspace", .writable = true, .call_order = &.{ .set, .get } },
    .{ .name = "loginScreenOnStart", .fallback = .{ .boolean = true }, .getter = "getLoginScreenOnStart", .setter = "setLoginScreenOnStart", .toggle = "toggleLoginScreenOnStart", .writable = true, .call_order = &.{ .toggle, .set, .get, .dismiss_login } },
    .{ .name = "slideToDashboardAfterPrintNow", .fallback = .{ .boolean = true }, .getter = "getSlideToDashboardAfterPrintNow", .setter = "setSlideToDashboardAfterPrintNow", .writable = true },
    .{ .name = "alwaysFrameBuildVolumeWithViewerCube", .fallback = .{ .boolean = true }, .getter = "getAlwaysFrameBuildVolumeWithViewerCube", .setter = "setAlwaysFrameBuildVolumeWithViewerCube", .writable = true },
    .{ .name = "allowModelsOutsideBuild", .fallback = .{ .boolean = false }, .getter = "getAllowModelsOutsideBuild", .setter = "setAllowModelsOutsideBuild", .writable = true },
    .{ .name = "showOrderPrintedPartsButton", .fallback = .{ .boolean = false }, .getter = "getShowOrderPrintedPartsButton", .setter = "setShowOrderPrintedPartsButton", .writable = true },
    .{ .name = "singleBrushManualSupportControls", .fallback = .{ .boolean = true }, .getter = "getSingleBrushManualSupportControls", .setter = "setSingleBrushManualSupportControls", .writable = true },
    .{ .name = "manualSupportHudVisible", .fallback = .{ .boolean = true }, .getter = "getManualSupportHudVisible", .setter = "setManualSupportHudVisible", .writable = true },
    .{ .name = "manualSupportHudExpanded", .fallback = .{ .boolean = true }, .getter = "getManualSupportHudExpanded", .setter = "setManualSupportHudExpanded", .writable = true },
    .{ .name = "alwaysUpdateTimeEstimateWhileEditing", .fallback = .{ .boolean = true }, .getter = "getAlwaysUpdateTimeEstimateWhileEditing", .setter = "setAlwaysUpdateTimeEstimateWhileEditing", .writable = true },
    .{ .name = "autoHotReload", .fallback = .{ .boolean = false }, .getter = "getAutoHotReload", .setter = "setAutoHotReload", .writable = true },
    .{ .name = "syncSupportSettingsWithSelectedModel", .fallback = .{ .boolean = true }, .getter = "getSyncSupportSettingsWithSelectedModel", .setter = "setSyncSupportSettingsWithSelectedModel", .writable = true },
    .{ .name = "autoSaveEnabled", .fallback = .{ .boolean = true }, .getter = "getAutoSaveEnabled", .setter = "setAutoSaveEnabled", .writable = true },
    .{ .name = "autoSaveIntervalMinutes", .fallback = .{ .integer = 2 }, .getter = "getAutoSaveIntervalMinutes", .setter = "setAutoSaveIntervalMinutes", .writable = true },
    .{ .name = "chordalToleranceUm", .fallback = .{ .real = 10.0 }, .getter = "getChordalToleranceUm", .setter = "setChordalToleranceUm", .writable = true },
    .{ .name = "angleToleranceDeg", .fallback = .{ .real = 5.0 }, .getter = "getAngleToleranceDeg", .setter = "setAngleToleranceDeg", .writable = true },
    .{ .name = "dynamicSceneRenderingEnabled", .fallback = .{ .boolean = true }, .getter = "getDynamicSceneRenderingEnabled", .setter = "setDynamicSceneRenderingEnabled", .writable = true },
    .{ .name = "dynamicDetailLevel", .fallback = .{ .integer = 1 }, .getter = "getDynamicDetailLevel", .setter = "setDynamicDetailLevel", .writable = true, .call_order = &.{ .get, .set, .budget }, .enum_type = "DynamicDetailLevel" },
    .{ .name = "isDarkMode", .fallback = .{ .boolean = false }, .getter = "getIsDarkMode", .setter = "setIsDarkMode", .toggle = "toggleIsDarkMode", .writable = true, .call_order = &.{ .get, .set, .toggle } },
    .{ .name = "embeddedServerAutoStart", .fallback = .{ .boolean = false }, .getter = "getEmbeddedServerAutoStart", .setter = "setEmbeddedServerAutoStart", .writable = true },
    .{ .name = "embeddedServerPort", .fallback = .{ .integer = 44388 }, .getter = "getEmbeddedServerPort", .setter = "setEmbeddedServerPort", .writable = true },
    .{ .name = "minEmbeddedServerPort", .fallback = .{ .integer = 1024 }, .constant = true },
    .{ .name = "maxEmbeddedServerPort", .fallback = .{ .integer = 65535 }, .constant = true },
};
const Action = enum { get, set, toggle, dismiss_login, budget, refresh_ordering };
const Method = struct { signature: [:0]const u8, result: [:0]const u8, action: Action, property: usize = 0 };
const signal_count = std.enums.values(Signal).len;
const signal_indices = blk: {
    @setEvalBranchQuota(10000);
    var indices: [specs.len]i32 = undefined;
    for (specs, &indices) |spec, *index| {
        index.* = -1;
        if (spec.constant) continue;
        for (std.enums.values(Signal)) |signal| {
            if (std.mem.eql(u8, @tagName(signal), spec.name ++ "Changed")) {
                index.* = @intFromEnum(signal);
                break;
            }
        }
        if (index.* < 0) @compileError("Preference notification missing");
    }
    break :blk indices;
};
const methods = blk: {
    @setEvalBranchQuota(20000);
    if (std.enums.values(MethodProperty).len != signal_count)
        @compileError("Preference method groups must cover every mutable property");
    var rows: []const Method = &.{};
    for (std.enums.values(MethodProperty)) |field| {
        const index = propertyIndex(@tagName(field));
        const spec = specs[index];
        for (spec.call_order) |action| {
            const signature = switch (action) {
                .get => spec.getter.? ++ "()",
                .set => spec.setter.? ++ "(" ++ spec.typeName() ++ ")",
                .toggle => spec.toggle.? ++ "()",
                .dismiss_login => "dismissLoginScreenFor90Days()",
                .budget => "budgetForDynamicDetailLevel(DynamicDetailLevel)",
                .refresh_ordering => unreachable,
            };
            const result = switch (action) {
                .get => spec.typeName(),
                .budget => "int",
                else => "void",
            };
            rows = rows ++ [_]Method{.{ .signature = signature, .result = result, .action = action, .property = index }};
        }
    }
    break :blk rows ++ [_]Method{.{ .signature = "_refreshOrdering()", .result = "void", .action = .refresh_ordering }};
};
const levels = [_][:0]const u8{ "Low", "Medium", "High", "Max" };
const budgets = [_]i32{ 3_000_000, 10_000_000, 30_000_000, 50_000_000 };

pub fn register() !void {
    if (detail_type == 0) detail_type = abi.preform_register_enum_type(class_name ++ "::DynamicDetailLevel", false);
    if (detail_type <= 0) return error.PreferenceEnumRegistrationFailed;
    try Object.register("LibPreForm.Native", "UiPreferencesRegistry");
}
pub fn createSingleton() !qt.QObject {
    const object = try Object.create(null);
    errdefer object.delete();
    if (@import("../qt/abi.zig").preform_register_native_singleton("UI", "UiPreferencesRegistry", @ptrCast(object.ptr), null) < 0) return error.PreferencesRegistrationFailed;
    return object;
}
pub const Preferences = struct {
    pub const qt_class_name = class_name;
    object: qt.QObject,
    settings: qt.QSettings,
    ordering_value: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        _ = builder.addClassInfo("RegisterEnumClassesUnscoped", "false");
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (methods) |entry| {
            const method = if (entry.action == .refresh_ordering) builder.addSlot(entry.signature) else builder.addMethod2(entry.signature, entry.result);
            if (entry.action == .get or entry.action == .budget) method.setConst();
            if (entry.action == .refresh_ordering) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        const enumeration = builder.addEnumerator("DynamicDetailLevel");
        defer enumeration.delete();
        enumeration.setIsScoped(true);
        const enum_meta_type = qt.QMetaType.new4(detail_type);
        defer enum_meta_type.delete();
        enumeration.setMetaType(enum_meta_type);
        inline for (levels, 0..) |level, index| _ = enumeration.addKey(level, @intCast(index));
        inline for (specs, 0..) |spec, index| {
            const property = if (spec.enum_type != null)
                builder.addProperty4(spec.name, spec.typeName(), enum_meta_type, signalIndex(index))
            else
                builder.addProperty32(spec.name, spec.typeName(), signalIndex(index));
            property.setEnumOrFlag(spec.enum_type != null);
            property.setReadable(true);
            property.setWritable(spec.writable);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(spec.writable);
            property.setConstant(spec.constant);
            property.delete();
        }
    }
    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        if (!abi.preform_set_enum_owner(detail_type, @ptrCast(meta.ptr))) return error.PreferenceEnumOwnerRegistrationFailed;
        if (!abi.preform_set_method_return_type(@ptrCast(meta.ptr), "getDynamicDetailLevel()", detail_type))
            return error.PreferenceEnumReturnRegistrationFailed;
        inline for (.{ "setDynamicDetailLevel(DynamicDetailLevel)", "budgetForDynamicDetailLevel(DynamicDetailLevel)" }) |signature| {
            if (!abi.preform_set_method_argument_type(@ptrCast(meta.ptr), signature, 0, detail_type))
                return error.PreferenceEnumArgumentRegistrationFailed;
        }
    }
    pub fn init(object: qt.QObject) !*Preferences {
        const self = try allocator.create(Preferences);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object) };
        self.settings.beginGroup("UiPreferencesRegistry");
        return self;
    }
    pub fn deinit(self: *Preferences) void {
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    pub fn ready(self: *Preferences) !void {
        self.ordering_value = (try self.read(propertyIndex("showOrderPrintedPartsButton"))).boolean;
        const features = native_context.featureFlags() catch return;
        if (!relay.onSignal(features, "flagsChanged()", self.object, self, "ui_preferences", refreshOrdering))
            return error.OrderingFeatureConnectionFailed;
    }
    fn refreshOrdering(self: *Preferences) !void {
        const current = (try self.read(propertyIndex("showOrderPrintedPartsButton"))).boolean;
        if (current == self.ordering_value) return;
        self.ordering_value = current;
        self.emit(propertyIndex("showOrderPrintedPartsButton"));
    }
    pub fn dispatch(self: *Preferences, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            (try self.read(@intCast(index))).write(args);
        } else if (call == Call.WriteProperty) {
            const property: usize = @intCast(index);
            if (specs[property].writable) try self.write(property, fromArgs(property, args, 0));
        } else if (call == Call.InvokeMetaMethod and index >= signal_count) {
            const method = methods[@as(usize, @intCast(index)) - signal_count];
            switch (method.action) {
                .get => (try self.read(method.property)).write(args),
                .set => try self.write(method.property, fromArgs(method.property, args, 1)),
                .toggle => try self.write(method.property, .{ .boolean = !(try self.read(method.property)).boolean }),
                .dismiss_login => {
                    const timestamp = qt.QVariant.new6(@intCast(qt.QDateTime.currentMSecsSinceEpoch() + 90 * std.time.ms_per_day));
                    defer timestamp.delete();
                    self.settings.setValue("loginScreenDismissedUntil", timestamp);
                },
                .budget => {
                    const level = qml.arg(i32, args, 1).*;
                    const value: Value = .{ .integer = if (level >= 0 and level < levels.len) budgets[@intCast(level)] else budgets[1] };
                    value.write(args);
                },
                .refresh_ordering => try self.refreshOrdering(),
            }
        }
    }
    fn read(self: *Preferences, index: usize) !Value {
        const spec = specs[index];
        if (spec.constant) return spec.fallback;
        if (std.mem.eql(u8, spec.name, "allowModelsOutsideBuild")) return .{ .boolean = try @import("../import/preferences.zig").allowModelsOutsideBuild(null) };
        const ordering = std.mem.eql(u8, spec.name, "showOrderPrintedPartsButton");
        const default = if (ordering) policy: {
            const features = native_context.featureFlags() catch return .{ .boolean = false };
            const enabled = features.property("formNowOrderingEnabled");
            defer enabled.delete();
            if (enabled.typeId() != qt.qmetatype_enums.Type.Bool) return error.InvalidOrderingFeatureFlag;
            if (!enabled.toBool()) return .{ .boolean = false };
            const locale = qt.QLocale.system();
            defer locale.delete();
            // Original fallback is US territory plus accepted Analytics and
            // Diagnostics. A saved choice overrides it, but not the feature flag.
            break :policy Value{ .boolean = locale.territory() == qt.qlocale_enums.Country.UnitedStates and @import("../consent/settings.zig").deviceDataAllowed() };
        } else spec.fallback;
        const fallback = default.variant();
        defer fallback.delete();
        const value = self.settings.value(spec.name, fallback);
        defer value.delete();
        if (std.mem.eql(u8, spec.name, "dynamicDetailLevel")) {
            const text = value.toString(allocator);
            defer allocator.free(text);
            for (levels, 0..) |level, position| if (std.mem.eql(u8, text, level)) return .{ .integer = @intCast(position) };
            return spec.fallback;
        }
        return switch (spec.fallback) {
            .boolean => .{ .boolean = value.toBool() },
            .integer => blk: {
                var valid = false;
                const number = value.toInt1(&valid);
                if (std.mem.eql(u8, spec.name, "embeddedServerPort") and (!valid or number < 1024 or number > 65535)) break :blk spec.fallback;
                break :blk .{ .integer = number };
            },
            .real => blk: {
                const number = value.toDouble();
                break :blk if (std.math.isFinite(number) and number > 0) .{ .real = number } else spec.fallback;
            },
        };
    }
    fn write(self: *Preferences, index: usize, value: Value) !void {
        const spec = specs[index];
        switch (value) {
            .real => |number| if (!std.math.isFinite(number) or number <= 0) return,
            .integer => |number| {
                if (std.mem.eql(u8, spec.name, "embeddedServerPort") and (number < 1024 or number > 65535)) return;
                if (std.mem.eql(u8, spec.name, "dynamicDetailLevel") and (number < 0 or number >= levels.len)) return;
            },
            .boolean => {},
        }
        const previous = try self.read(index);
        const equal = switch (value) {
            .real => |number| @abs(previous.real - number) * 1e12 <= @min(@abs(previous.real), @abs(number)),
            else => std.meta.eql(previous, value),
        };
        if (equal) return;
        const outside_before = if (std.mem.eql(u8, spec.name, "workspace")) try self.read(propertyIndex("allowModelsOutsideBuild")) else null;
        const stored = if (std.mem.eql(u8, spec.name, "dynamicDetailLevel")) qt.QVariant.new24(levels[@intCast(value.integer)]) else value.variant();
        defer stored.delete();
        self.settings.setValue(spec.name, stored);
        if (std.mem.eql(u8, spec.name, "showOrderPrintedPartsButton")) return self.refreshOrdering();
        self.emit(index);
        if (outside_before) |before| if (!std.meta.eql(before, try self.read(propertyIndex("allowModelsOutsideBuild")))) self.emit(propertyIndex("allowModelsOutsideBuild"));
    }
    fn emit(self: *Preferences, index: usize) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, signalIndex(index), &args);
    }
};
fn fromArgs(index: usize, args: qml.Args, position: usize) Value {
    return switch (specs[index].fallback) {
        .boolean => .{ .boolean = qml.arg(bool, args, position).* },
        .integer => .{ .integer = qml.arg(i32, args, position).* },
        .real => .{ .real = qml.arg(f64, args, position).* },
    };
}
fn signalIndex(index: usize) i32 {
    return signal_indices[index];
}
fn propertyIndex(comptime name: []const u8) usize {
    inline for (specs, 0..) |spec, index| if (comptime std.mem.eql(u8, spec.name, name)) return index;
    @compileError("Unknown desktop preference");
}
