//! Mac desktop translation semantics over native scene snapshots and tasks.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const api_handle = @import("../native/api.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Field = enum(i32) { scene, api, selectionCentroid, translationLegal };
const Signal = enum(i32) { selectionCentroidChanged, translationLegalChanged, sceneApplied, relativeApplied };
const Method = enum(i32) { applyAbsolute = std.enums.values(Signal).len, applyRelative, centerXY };
const Axis = enum(i32) { X, Y, Z };
var axis_type: i32 = 0;
extern fn preform_translate_snapshot(usize, qt.QObject, *[3]f32, *bool) callconv(.c) ?*anyopaque;
extern fn preform_translate_release(*anyopaque) callconv(.c) void;
extern fn preform_translate_apply(*anyopaque, *anyopaque, *const [3]f32, *?*anyopaque, *anyopaque) callconv(.c) c_int;

pub fn register() !void {
    try api_handle.register();
    axis_type = abi.preform_register_enum_type(Controller.qt_class_name ++ "::Axis", false);
    if (axis_type <= 0) return error.TranslationAxisTypeRegistrationFailed;
    try Object.register("LibPreForm", "FlyoutTranslateController");
}

const Controller = struct {
    pub const qt_class_name = "PreForm::Core::FlyoutTranslateController";
    object: qt.QObject,
    snapshot: ?*anyopaque = null,
    api: ?api_handle.Reference = null,
    centroid: [3]f32 = @splat(0),
    legal: bool = false,

    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        if (!abi.preform_set_enum_owner(axis_type, @ptrCast(meta.ptr))) return error.TranslationAxisOwnerRegistrationFailed;
        inline for (.{ "applyAbsolute(Axis,double)", "applyRelative(Axis,double)" }) |signature| {
            if (!abi.preform_set_method_argument_type(@ptrCast(meta.ptr), signature, 0, axis_type)) return error.TranslationAxisArgumentRegistrationFailed;
        }
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ if (signal == .sceneApplied) "(PreForm::Core::QmlScene*,QString)" else "()");
            if (signal == .sceneApplied) descriptor.setParameterNames(allocator, &.{ "newScene", "undoMessage" });
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ if (method == .centerXY) "()" else "(Axis,double)", "void");
            if (method != .centerXY) descriptor.setParameterNames(allocator, &.{ "axis", "value" });
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const input = field == .scene or field == .api;
            const descriptor = builder.addProperty32(@tagName(field), switch (field) {
                .scene => "PreForm::Core::QmlScene*",
                .api => api_handle.class_name ++ "*",
                .selectionCentroid => "QVector3D",
                .translationLegal => "bool",
            }, switch (field) {
                .selectionCentroid => @intFromEnum(Signal.selectionCentroidChanged),
                .translationLegal => @intFromEnum(Signal.translationLegalChanged),
                else => -1,
            });
            descriptor.setReadable(true);
            descriptor.setWritable(input);
            descriptor.setStdCppSet(input);
            descriptor.setEnumOrFlag(field != .translationLegal);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
        const axes = builder.addEnumerator("Axis");
        axes.setIsScoped(true);
        const meta = qt.QMetaType.new4(axis_type);
        defer meta.delete();
        axes.setMetaType(meta);
        inline for (std.enums.values(Axis)) |axis| _ = axes.addKey(@tagName(axis), @intFromEnum(axis));
        axes.delete();
    }

    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        if (self.snapshot) |snapshot| preform_translate_release(snapshot);
        if (self.api) |*reference| reference.api.release(reference.library);
        allocator.destroy(self);
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn setScene(self: *Controller, object: qt.QObject) !void {
        var center: [3]f32 = undefined;
        var legal: bool = undefined;
        const library = try native_context.library();
        const snapshot = preform_translate_snapshot(library.base, object, &center, &legal) orelse return error.TranslationSnapshotFailed;
        if (self.snapshot) |previous| preform_translate_release(previous);
        self.snapshot = snapshot;
        if (!std.mem.eql(f32, &self.centroid, &center)) {
            self.centroid = center;
            self.emit(.selectionCentroidChanged);
        }
        if (self.legal != legal) {
            self.legal = legal;
            self.emit(.translationLegalChanged);
        }
    }
    fn apply(self: *Controller, delta: *const [3]f32) !bool {
        const snapshot = self.snapshot orelse return false;
        const reference = self.api orelse return false;
        var result: ?*anyopaque = null;
        const message = qt.QVariant.new24("");
        defer message.delete();
        switch (preform_translate_apply(snapshot, reference.api.object.?, delta, &result, message.data().?)) {
            0 => return false,
            1 => {},
            else => return error.NativeTranslationFailed,
        }
        const object = qt.QObject{ .ptr = @ptrCast(result orelse return error.MissingTranslationResult) };
        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        var args = [_]?*anyopaque{ null, @ptrCast(&result), message.data() };
        Object.emit(self.object, @intFromEnum(Signal.sceneApplied), &args);
        return true;
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                // The original input-only setters deliberately read back null.
                .scene, .api => qml.arg(?*anyopaque, args, 0).* = null,
                .translationLegal => qml.arg(bool, args, 0).* = self.legal,
                .selectionCentroid => {
                    const vector = qt.QVector3D.new5(self.centroid[0], self.centroid[1], self.centroid[2]);
                    defer vector.delete();
                    const value = qml.variant(qt.qmetatype_enums.Type.QVector3D, @ptrCast(vector.ptr));
                    defer value.delete();
                    try qml.store(args[0], qt.qmetatype_enums.Type.QVector3D, value);
                },
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const pointer = qml.arg(?*anyopaque, args, 0).* orelse return;
            const object = qt.QObject{ .ptr = @ptrCast(pointer) };
            switch (@as(Field, @enumFromInt(index))) {
                .scene => try self.setScene(object),
                .api => {
                    const reference = try api_handle.retain(object);
                    if (self.api) |*previous| previous.api.release(previous.library);
                    self.api = reference;
                },
                else => {},
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (index < std.enums.values(Signal).len) return;
            const method: Method = @enumFromInt(index);
            var delta: [3]f32 = @splat(0);
            if (method == .centerXY) {
                delta = .{ -self.centroid[0], -self.centroid[1], 0 };
            } else {
                const axis = qml.arg(i32, args, 1).*;
                if (axis >= 0 and axis < 3) {
                    const component: usize = @intCast(axis);
                    const value: f32 = @floatCast(qml.arg(f64, args, 2).*);
                    delta[component] = value - if (method == .applyAbsolute) self.centroid[component] else @as(f32, 0);
                }
            }
            if (try self.apply(&delta) and method == .applyRelative) self.emit(.relativeApplied);
        }
    }
};
