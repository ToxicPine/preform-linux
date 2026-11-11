//! Original tour navigation; completion and cancellation belong to its QML view.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const step = @import("step.zig");
const pages = @import("pages.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Controller);
const Signal = enum(i32) { currentStepChanged, completed, aborted };
const Method = enum(i32) { qml_next = std.enums.values(Signal).len, qml_previous };
const Field = enum(i32) { numberOfSteps, currentStepIndex, currentStep };

pub fn register() !void {
    try step.register();
    try Object.register("UI.Onboarding", "OnboardingController");
}

const Controller = struct {
    pub const qt_class_name = "PreForm::UI::Onboarding::OnboardingController";
    object: qt.QObject,
    values: []step.Values,
    index: usize = 0,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (std.enums.values(Method)) |method| {
            const descriptor = builder.addMethod2(@tagName(method) ++ "()", "void");
            descriptor.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), if (field == .currentStep) step.pointer_name else "int", if (field == .numberOfSteps) -1 else 0);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(field == .numberOfSteps);
            property.setDesignable(true);
            property.setStored(true);
            property.setEnumOrFlag(field == .currentStep);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .values = try pages.load() };
        return self;
    }
    pub fn deinit(self: *Controller) void {
        pages.destroy(self.values);
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            switch (@as(Field, @enumFromInt(index))) {
                .numberOfSteps => qml.arg(i32, args, 0).* = @intCast(self.values.len),
                .currentStepIndex => qml.arg(i32, args, 0).* = @intCast(self.index),
                .currentStep => {
                    const snapshot = try step.create(self.values[self.index]);
                    qml.arg(?*anyopaque, args, 0).* = @ptrCast(snapshot.ptr);
                },
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |_| {
                Object.emit(self.object, index, args[0..1]);
                return;
            }
            switch (@as(Method, @enumFromInt(index))) {
                .qml_next => {
                    if (self.index + 1 >= self.values.len) return;
                    self.index += 1;
                },
                .qml_previous => {
                    if (self.index == 0) return;
                    self.index -= 1;
                },
            }
            var arguments = [_]?*anyopaque{null};
            Object.emit(self.object, @intFromEnum(Signal.currentStepChanged), &arguments);
        }
    }
};
