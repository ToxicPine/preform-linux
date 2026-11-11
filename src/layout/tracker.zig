//! Material-derived layout defaults and the original BP2/reset policy.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const native_context = @import("../native/context.zig");
const options = @import("options.zig");
const relay = @import("../qt/relay.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Tracker);
const Call = qt.qobjectdefs_enums.Call;
const Signal = enum(i32) { defaultsChanged, isModifiedChanged };
const Field = enum(i32) { options, modelSpacingMin, modelSpacingMax, distanceFromWallMin, distanceFromWallMax, isModified };
const Method = enum(i32) { qml_reset = 2, qml_setBp2Optimized };

pub fn createSingleton() !qt.QObject {
    try options.register();
    try Object.registerUncreatable("LibPreForm.Native", "AutoLayoutOptionsTrackerObject");
    try Object.alias("LibPreForm", "AutoLayoutOptionsTracker");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "AutoLayoutOptionsTracker", @ptrCast(object.ptr), null) < 0)
        return error.LayoutTrackerRegistrationFailed;
    return object;
}

const Tracker = struct {
    pub const qt_class_name = "PreForm::LibPreForm::AutoLayoutOptionsTracker";
    object: qt.QObject,
    options_object: qt.QObject,
    defaults: options.Values = .{},
    material_spacing: f64 = 2,
    material_margin: f64 = 5,
    spacing_min: f64 = 0,
    spacing_max: f64 = 15,
    bp2: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ (if (method == .qml_reset) "()" else "(bool)"), "void");
            if (method == .qml_setBp2Optimized) descriptor.setParameterNames(allocator, &.{"bp2Optimized"});
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const constant = field == .options or field == .distanceFromWallMin or field == .distanceFromWallMax;
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .options => "PreForm::LibPreForm::AutoLayoutOptions*",
                .isModified => "bool",
                else => "double",
            }, if (constant) -1 else @intFromEnum(if (field == .isModified) Signal.isModifiedChanged else Signal.defaultsChanged));
            descriptor.setReadable(true);
            descriptor.setWritable(false);
            descriptor.setConstant(constant);
            descriptor.setEnumOrFlag(field == .options);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Tracker {
        const self = try allocator.create(Tracker);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .options_object = try options.create(object) };
        return self;
    }
    pub fn ready(self: *Tracker) !void {
        if (!relay.onSignal(self.options_object, "changed()", self.object, self, "AutoLayoutOptionsTracker", optionsChanged) or
            !relay.onPropertyChange((try native_context.get()).project_info, "activeKnobs", self.object, self, "AutoLayoutOptionsTracker", refresh))
            return error.LayoutTrackerConnectionFailed;
        try self.refresh();
    }
    pub fn deinit(self: *Tracker) void {
        // QObject owns the editable child and disconnects both relays.
        allocator.destroy(self);
    }
    fn emit(self: *Tracker, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn optionsChanged(self: *Tracker) void {
        self.emit(.isModifiedChanged);
    }
    fn refresh(self: *Tracker) !void {
        const info = qt.QObject{ .ptr = @ptrCast((try native_context.get()).project_info) };
        const group = try abi.objectProperty(try abi.objectProperty(info, "activeKnobs"), "autoLayout");
        if (!group.inherits("knobs::AutoLayout")) return error.ExpectedNativeLayoutKnobs;
        self.material_spacing = try scalar(group, "packing3dDefaultModelSpacing_mm");
        self.material_margin = try scalar(group, "packing3dDistanceFromWall_mm");
        const bounds = group.property("packing3dModelSpacingMinMax_mm");
        defer bounds.delete();
        if (bounds.typeId() != qt.qmetatype_enums.Type.QVariantList) return error.NativeLayoutBoundsTypeMismatch;
        const values = bounds.toList(allocator);
        defer {
            for (values) |value| value.delete();
            allocator.free(values);
        }
        // The original keeps the previous limits unless the vector has two
        // entries. Limits guide the UI; direct setters do not clamp values.
        if (values.len == 2) {
            const low = values[0].toDouble();
            const high = values[1].toDouble();
            if (low != self.spacing_min or high != self.spacing_max) {
                self.spacing_min = low;
                self.spacing_max = high;
                self.emit(.defaultsChanged);
            }
        }
        self.rebuildDefaults(true);
    }
    fn rebuildDefaults(self: *Tracker, reset_unchanged: bool) void {
        const next = options.Values{ .modelSpacing = self.material_spacing, .distanceFromWall = self.material_margin, .allowIntersectingSupports = self.bp2, .optimizeForBP2 = self.bp2 };
        const changed = !std.meta.eql(self.defaults, next);
        if (changed) {
            self.defaults = next;
            self.emit(.defaultsChanged);
            self.emit(.isModifiedChanged);
        }
        if (changed or reset_unchanged) options.assign(self.options_object, self.defaults);
    }
    pub fn dispatch(self: *Tracker, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .options => if (qml.result(?*anyopaque, args)) |result| {
                    result.* = @ptrCast(self.options_object.ptr);
                },
                .isModified => if (qml.result(bool, args)) |result| {
                    result.* = !std.meta.eql(options.values(self.options_object), self.defaults);
                },
                else => if (qml.result(f64, args)) |result| {
                    result.* = switch (@as(Field, @enumFromInt(index))) {
                        .modelSpacingMin => self.spacing_min,
                        .modelSpacingMax => self.spacing_max,
                        .distanceFromWallMin => 0,
                        .distanceFromWallMax => 50,
                        else => unreachable,
                    };
                },
            }
        } else if (call == Call.InvokeMetaMethod and index >= @intFromEnum(Method.qml_reset)) {
            switch (@as(Method, @enumFromInt(index))) {
                .qml_reset => options.assign(self.options_object, self.defaults),
                .qml_setBp2Optimized => {
                    self.bp2 = qml.arg(bool, args, 1).*;
                    self.rebuildDefaults(false);
                },
            }
        }
    }
};

fn scalar(object: qt.QObject, name: [:0]const u8) !f64 {
    const value = object.property(name);
    defer value.delete();
    if (value.typeId() != qt.qmetatype_enums.Type.Double) return error.NativeLayoutDefaultTypeMismatch;
    return value.toDouble();
}
