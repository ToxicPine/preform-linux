//! Original orientation cards, category filtering and degree/radian state.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const cards = @import("../card.zig");
const selections = @import("../selection.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
pub const Choice = cards.Orientation;
const Signal = enum(i32) { selectionChanged, selectedOrientationChanged, orientationSelectionModelChanged, tiltAngleChanged };
const Method = enum(i32) { onSelectionChanged = std.enums.values(Signal).len, qml_isTiltOption, modelSelected };
const options = .{
    .{ Choice.flat, "Flat", "Flat surfaces will face directly toward the build platform." },
    .{ Choice.vertical, "Vertical", "Print models vertically. Best to fit large numbers of models on one build platform." },
    .{ Choice.vertical_splint, "Vertical", "Print splints vertically. Best to fit large numbers of models on one build platform." },
    .{ Choice.tilted, "Tilted By:", "Tilt models to control support placement." },
    .{ Choice.none, "None", "Don't change model orientation as part of print setup." },
};

pub fn register() !void {
    try cards.register();
    try selections.register();
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "OrientationStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits(Step.qt_class_name)) return error.ExpectedOrientationStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, category: i32, number: i32) !*Step {
    if (number < 0) return error.InvalidJobSetupStepNumber;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    self.category = category;
    const value = qt.QVariant.new4(number);
    defer value.delete();
    try self.base.set(.number, value);
    return self;
}

pub const Settings = struct { enabled: bool, rotation: [3]f32 };
pub const Step = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::OrientationStep";
    pub const Base = base.Object;
    base: base.Step,
    selected: Choice = .none,
    tilt_radians: ?f64 = null,
    category: i32 = 0,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const signal = builder.addSignal(@tagName(name) ++ "()");
            signal.delete();
        }
        inline for (std.enums.values(Method)) |name| {
            const signature = @tagName(name) ++ if (name == .qml_isTiltOption) "(" ++ cards.Card.pointer_name ++ ")" else "()";
            const method = if (name == .qml_isTiltOption) builder.addMethod2(signature, "bool") else builder.addSlot(signature);
            if (name == .qml_isTiltOption) method.setParameterNames(allocator, &.{"card"}) else method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        const model = builder.addProperty32("orientationSelectionModel", selections.Selection.qt_class_name ++ "*", @intFromEnum(Signal.orientationSelectionModelChanged));
        model.setReadable(true);
        model.setWritable(false);
        model.setEnumOrFlag(true);
        model.setDesignable(true);
        model.setStored(true);
        model.delete();
        const angle = builder.addProperty32("tiltAngle", "double", @intFromEnum(Signal.tiltAngleChanged));
        angle.setReadable(true);
        angle.setWritable(true);
        angle.setDesignable(true);
        angle.setStored(true);
        angle.delete();
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object) };
        errdefer {
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{
            .{ base.Field.short_title, "Orientation" },
            .{ base.Field.title, "Choose Orientation" },
            .{ base.Field.description, "Automatically orients your parts according to your preferences." },
        }) |entry| {
            const text = translated(entry[1]);
            defer allocator.free(text);
            try self.base.text(entry[0], text);
        }
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupOrientationStep.qml");
        const half = qt.QVariant.new8(true);
        defer half.delete();
        try self.base.set(.half_width, half);
        const section = qt.QVariant.new4(@intFromEnum(base.Section.model_settings));
        defer section.delete();
        try self.base.set(.section, section);
        try self.updateSummary();
        return self;
    }
    pub fn ready(self: *Step) !void {
        const connection = qt.QObject.connect(self.base.object, "2selectionChanged()", self.base.object, "1onSelectionChanged()");
        connection.delete();
    }
    pub fn deinit(self: *Step) void {
        self.base.release();
        allocator.destroy(self);
    }
    pub fn select(self: *Step, choice: Choice) void {
        if (self.selected == choice) return;
        self.selected = choice;
        self.emit(.selectionChanged);
        self.emit(.orientationSelectionModelChanged);
    }
    pub fn degrees(self: *Step) f64 {
        return (self.tilt_radians orelse 0) * (180.0 / std.math.pi);
    }
    pub fn setDegrees(self: *Step, value: f64) void {
        const radians = value * (std.math.pi / 180.0);
        if (self.tilt_radians) |current| if (current == radians) return;
        self.tilt_radians = radians;
        self.emit(.tiltAngleChanged);
    }
    pub fn settings(self: *Step) Settings {
        return .{
            .enabled = self.selected != .none,
            .rotation = .{
                0,
                switch (self.selected) {
                    .none, .flat => 0,
                    .vertical => -90,
                    .vertical_splint => 90,
                    // The control displays zero before its first edit. Upstream's
                    // unchecked optional angle throws when this visible choice is used.
                    .tilted => @floatCast(self.degrees()),
                },
                0,
            },
        };
    }
    fn updateSummary(self: *Step) !void {
        inline for (options) |entry| if (self.selected == entry[0]) {
            const text = translated(entry[1]);
            defer allocator.free(text);
            const value = qt.QVariant.new24(text);
            defer value.delete();
            try self.base.setSummary(value);
            return;
        };
        unreachable;
    }
    fn makeModel(self: *Step) !*selections.Selection {
        const result = try selections.create(null);
        errdefer result.object.delete();
        inline for (options) |entry| {
            if (!((self.category == 1 and entry[0] == .vertical) or (self.category == 0 and entry[0] == .vertical_splint))) {
                const card = try cards.createPresentation(result.object);
                card.choice = .{ .orientation = entry[0] };
                const title = translated(entry[1]);
                defer allocator.free(title);
                try card.text(.title, title);
                const description = translated(entry[2]);
                defer allocator.free(description);
                try card.text(.description, description);
                try result.add(card);
            }
        }
        result.selected = .{ .orientation = self.selected };
        inline for (.{ .{ "2selectionChanged()", "1modelSelected()" }, .{ "2cardClicked()", "2cardClicked()" } }) |connection| {
            const handle = qt.QObject.connect(result.object, connection[0], self.base.object, connection[1]);
            handle.delete();
        }
        qt.QJSEngine.setObjectOwnership(result.object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
        return result;
    }
    fn emit(self: *Step, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.base.object, @intFromEnum(signal), &args);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            if (index == 0) qml.arg(?*anyopaque, args, 0).* = @ptrCast((try self.makeModel()).object.ptr) else qml.arg(f64, args, 0).* = self.degrees();
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty and index == 1) {
            self.setDegrees(qml.arg(f64, args, 0).*);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| return self.emit(signal);
            switch (@as(Method, @enumFromInt(index))) {
                .onSelectionChanged => try self.updateSummary(),
                .modelSelected => {
                    const value = (try selections.from(self.base.object.sender())).selected orelse return;
                    if (value == .orientation) self.select(value.orientation);
                },
                .qml_isTiltOption => if (args[0]) |destination| {
                    const pointer = qml.arg(?*anyopaque, args, 1).*;
                    var tilted = false;
                    if (pointer) |address| {
                        const object: qt.QObject = .{ .ptr = @ptrCast(address) };
                        if (object.inherits(cards.Card.qt_class_name)) {
                            const card = cards.Object.from(object);
                            if (card.choice) |choice| tilted = choice == .orientation and choice.orientation == .tilted;
                        }
                    }
                    @as(*bool, @ptrCast(destination)).* = tilted;
                },
            }
        }
    }
};
fn translated(source: [:0]const u8) []const u8 {
    return qt.QCoreApplication.translate(allocator, Step.qt_class_name, source);
}
