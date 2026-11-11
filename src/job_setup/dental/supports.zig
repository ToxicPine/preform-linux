//! Dental support controls over the SDK's complete UiSupportSettings value.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const native_context = @import("../../native/context.zig");
const registry = @import("server_registry");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
const Type = qt.qmetatype_enums.Type;
const Signal = enum(i32) { settingsChanged, defaultsChanged };
const Field = enum { useSupports, showUseBreakawaySupports, raftType, includeRaftLabel, useBreakawaySupports, density, touchtipSize_mm, internalSupports, bundledSupports, raftTypeDefault, includeRaftLabelDefault, useBreakawaySupportsDefault, densityRange, pointSizeRange, pointSizeGeneralWarningThreshold_mm, pointSizeMaterialWarningThreshold_mm, internalSupportsDefault, bundledSupportsDefault };
const fields = .{
    .{ "bool", Type.Bool, true, false },
    .{ "bool", Type.Bool, false, false },
    .{ "PreForm::Core::RaftType", Type.Int, true, true },
    .{ "bool", Type.Bool, true, false },
    .{ "bool", Type.Bool, true, false },
    .{ "double", Type.Double, true, false },
    .{ "double", Type.Double, true, false },
    .{ "bool", Type.Bool, true, false },
    .{ "bool", Type.Bool, true, false },
    .{ "PreForm::Core::RaftType", Type.Int, false, true },
    .{ "bool", Type.Bool, false, false },
    .{ "bool", Type.Bool, false, false },
    .{ "QVariantMap", Type.QVariantMap, false, true },
    .{ "QVariantMap", Type.QVariantMap, false, true },
    .{ "float", Type.Float, false, false },
    .{ "float", Type.Float, false, false },
    .{ "bool", Type.Bool, false, false },
    .{ "bool", Type.Bool, false, false },
};
extern fn preform_job_support_defaults(usize, ?*const anyopaque, usize, *Settings, *anyopaque) callconv(.c) c_int;
extern fn preform_job_support_equal(usize, *const Settings, *const Settings, *bool) callconv(.c) c_int;
extern fn preform_job_support_to_qml(usize, *const Settings, *anyopaque) callconv(.c) c_int;

// Only exposed fields are named; hidden native values and optional payloads
// travel intact through material changes and controller snapshots.
pub const Settings = extern struct {
    density: f64,
    hidden_08: [8]u8,
    point: f64,
    internal: bool,
    bundled: bool,
    hidden_1a: [30]u8,
    label: bool,
    hidden_39: [3]u8,
    raft: i32,
    hidden_40: [28]u8,
    breakaway: bool,
    hidden_5d: [11]u8,
};
comptime {
    if (@sizeOf(Settings) != 104 or @offsetOf(Settings, "label") != 0x38 or @offsetOf(Settings, "breakaway") != 0x5c)
        @compileError("UiSupportSettings layout changed");
}
pub fn register() !void {
    const library = try native_context.library();
    if (@import("../../qt/abi.zig").preform_register_meta_type(library.pointer(*const anyopaque, registry.lifecycle.support_raft_type)) <= 0)
        return error.NativeSupportRaftTypeUnavailable;
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "SupportsStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits(Step.qt_class_name)) return error.ExpectedSupportsStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, number: i32) !*Step {
    if (number < 0) return error.InvalidJobSetupStepNumber;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    const value = qt.QVariant.new4(number);
    defer value.delete();
    try self.base.set(.number, value);
    return self;
}
fn emptyMap() qt.QVariant {
    const meta = qt.QMetaType.new4(Type.QVariantMap);
    defer meta.delete();
    return qt.QVariant.new2(meta);
}

pub const Step = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::SupportsStep";
    pub const Base = base.Object;
    base: base.Step,
    use_supports: bool = true,
    show_breakaway: bool = false,
    value: Settings = undefined,
    defaults: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ "()");
            signal.delete();
        }
        const slot = builder.addSlot("onSettingsChanged()");
        slot.setAccess(qt.qmetaobject_enums.Access.Private);
        slot.delete();
        inline for (std.enums.values(Field), fields, 0..) |field, spec, index| {
            const property = builder.addProperty32(@tagName(field), spec[0], if (index < 9) 0 else 1);
            property.setReadable(true);
            property.setWritable(spec[2]);
            property.setStdCppSet(spec[2]);
            property.setEnumOrFlag(spec[3]);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object), .defaults = emptyMap() };
        errdefer self.deinit();
        const library = try native_context.library();
        if (preform_job_support_defaults(library.base, null, 0, &self.value, self.defaults.data().?) != 1)
            return error.NativeSupportDefaultsFailed;
        inline for (.{
            .{ base.Field.short_title, "Supports" },
            .{ base.Field.title, "Supports" },
            .{ base.Field.description, "Automatically support parts according to your preferences." },
        }) |entry| {
            const text = qt.QCoreApplication.translate(allocator, qt_class_name, entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupSupportsStep.qml");
        const half = qt.QVariant.new8(true);
        defer half.delete();
        try self.base.set(.half_width, half);
        const section = qt.QVariant.new4(@intFromEnum(base.Section.model_settings));
        defer section.delete();
        try self.base.set(.section, section);
        return self;
    }
    pub fn ready(self: *Step) !void {
        const connection = qt.QObject.connect(self.base.object, "2settingsChanged()", self.base.object, "1onSettingsChanged()");
        connection.delete();
    }
    pub fn deinit(self: *Step) void {
        self.defaults.delete();
        self.base.release();
        allocator.destroy(self);
    }
    pub fn configure(self: *Step, profile: qt.QObject) !void {
        var next: Settings = undefined;
        const info = emptyMap();
        defer info.delete();
        const library = try native_context.library();
        if (preform_job_support_defaults(library.base, @ptrCast(profile.ptr), registry.objects.material_provider.size, &next, info.data().?) != 1)
            return error.NativeSupportDefaultsFailed;
        try self.replace(next);
        if (!sameDefaults(self.defaults, info)) {
            self.defaults.swap(info);
            self.emit(.defaultsChanged);
        }
    }
    pub fn replace(self: *Step, value: Settings) !void {
        var equal = false;
        if (preform_job_support_equal((try native_context.library()).base, &self.value, &value, &equal) != 1)
            return error.NativeSupportComparisonFailed;
        if (equal) return;
        self.value = value;
        self.emit(.settingsChanged);
    }
    pub fn setShowBreakaway(self: *Step, visible: bool) void {
        if (self.show_breakaway == visible) return;
        self.show_breakaway = visible;
        self.emit(.settingsChanged);
    }
    pub fn settings(self: *const Step) ?Settings {
        return if (self.use_supports) self.value else null;
    }
    pub fn toQml(self: *const Step) !qt.QVariant {
        const result = emptyMap();
        errdefer result.delete();
        if (self.use_supports and preform_job_support_to_qml((try native_context.library()).base, &self.value, result.data().?) != 1)
            return error.NativeSupportConversionFailed;
        return result;
    }
    fn emit(self: *Step, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }
    fn updateSummary(self: *Step) !void {
        const source: [:0]const u8 = if (!self.use_supports) "No Supports" else switch (self.value.raft) {
            0 => "Full Raft",
            1 => "Mini Rafts",
            2 => "No Raft",
            else => return error.InvalidRaftType,
        };
        const text = qt.QCoreApplication.translate(allocator, qt_class_name, source);
        defer allocator.free(text);
        const value = qt.QVariant.new24(text);
        defer value.delete();
        try self.base.setSummary(value);
    }
    fn read(self: *Step, field: Field) !qt.QVariant {
        return switch (field) {
            .useSupports => qt.QVariant.new8(self.use_supports),
            .showUseBreakawaySupports => qt.QVariant.new8(self.show_breakaway),
            .raftType => qt.QVariant.new4(self.value.raft),
            .includeRaftLabel => qt.QVariant.new8(self.value.label),
            .useBreakawaySupports => qt.QVariant.new8(self.value.breakaway),
            .density => qt.QVariant.new9(self.value.density),
            .touchtipSize_mm => qt.QVariant.new9(self.value.point),
            .internalSupports => qt.QVariant.new8(self.value.internal),
            .bundledSupports => qt.QVariant.new8(self.value.bundled),
            else => result: {
                var map = self.defaults.toMap(allocator);
                defer releaseMap(&map);
                if (map.get(@tagName(field))) |value| break :result qt.QVariant.new3(value);
                break :result switch (field) {
                    .raftTypeDefault => qt.QVariant.new4(0),
                    .includeRaftLabelDefault, .internalSupportsDefault, .bundledSupportsDefault => qt.QVariant.new8(true),
                    .useBreakawaySupportsDefault => qt.QVariant.new8(false),
                    .densityRange, .pointSizeRange => emptyMap(),
                    .pointSizeGeneralWarningThreshold_mm, .pointSizeMaterialWarningThreshold_mm => qt.QVariant.new10(0),
                    else => unreachable,
                };
            },
        };
    }
    fn write(self: *Step, field: Field, args: qml.Args) void {
        switch (field) {
            .useSupports => if (!assign(bool, &self.use_supports, qml.arg(bool, args, 0).*)) return,
            .raftType => {
                const value = qml.arg(i32, args, 0).*;
                if (value < 0 or value > 2) return;
                if (!assign(i32, &self.value.raft, value)) return;
            },
            .includeRaftLabel => if (!assign(bool, &self.value.label, qml.arg(bool, args, 0).*)) return,
            .useBreakawaySupports => if (!assign(bool, &self.value.breakaway, qml.arg(bool, args, 0).*)) return,
            .internalSupports => if (!assign(bool, &self.value.internal, qml.arg(bool, args, 0).*)) return,
            .bundledSupports => if (!assign(bool, &self.value.bundled, qml.arg(bool, args, 0).*)) return,
            .density => {
                const value: f64 = @as(f32, @floatCast(qml.arg(f64, args, 0).*));
                if (!assign(f64, &self.value.density, value)) return;
            },
            .touchtipSize_mm => {
                const value = qml.arg(f64, args, 0).*;
                if (close(self.value.point, value)) return;
                self.value.point = value;
            },
            else => return,
        }
        self.emit(.settingsChanged);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            inline for (std.enums.values(Field), fields, 0..) |field, spec, i| if (index == i) {
                const value = try self.read(field);
                defer value.delete();
                qt.QMetaType.destruct(spec[1], args[0].?);
                _ = qt.QMetaType.construct(spec[1], args[0].?, value.constData());
            };
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            inline for (std.enums.values(Field), fields, 0..) |field, spec, i| if (index == i and spec[2]) self.write(field, args);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| self.emit(signal) else if (index == 2) try self.updateSummary();
        }
    }
};
fn assign(comptime T: type, destination: *T, value: T) bool {
    if (destination.* == value) return false;
    destination.* = value;
    return true;
}
fn close(a: f64, b: f64) bool {
    const delta = @abs(a - b);
    return delta < std.math.floatMin(f64) or delta < std.math.floatEps(f64) * @abs(a + b);
}
fn releaseMap(map: *std.array_hash_map.String(qt.QVariant)) void {
    for (map.keys()) |key| allocator.free(key);
    for (map.values()) |value| value.delete();
    map.deinit(allocator);
}
fn sameDefaults(left: qt.QVariant, right: qt.QVariant) bool {
    var a = left.toMap(allocator);
    defer releaseMap(&a);
    var b = right.toMap(allocator);
    defer releaseMap(&b);
    const av = a.get("comparison") orelse return false;
    const bv = b.get("comparison") orelse return false;
    const aa = av.toList(allocator);
    defer {
        for (aa) |value| value.delete();
        allocator.free(aa);
    }
    const bb = bv.toList(allocator);
    defer {
        for (bb) |value| value.delete();
        allocator.free(bb);
    }
    if (aa.len != bb.len) return false;
    for (aa, bb, 0..) |x, y, i| {
        if (i < 6) {
            if (!close(x.toDouble(), y.toDouble())) return false;
        } else {
            const meta = x.metaType();
            defer meta.delete();
            if (!meta.equals(x.constData(), y.constData())) return false;
        }
    }
    return true;
}
