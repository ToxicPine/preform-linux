//! Native-backed choices for the original typed job setup interface.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const profiles = @import("../print_settings/resolver.zig");
const cards = @import("card.zig");
const selections = @import("selection.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(Factory);

pub fn register() !void {
    try cards.register();
    try selections.register();
    try Object.register("LibPreForm.Native", "JobSetupSelectionFactory");
}

pub fn thicknesses(parent: qt.QObject, machine: qt.QVariant, material: []const u8, incoming: ?cards.Thickness) !*selections.Selection {
    const catalog = try profiles.availableProfiles(machine);
    defer catalog.delete();
    const entries = catalog.toList(allocator);
    defer allocator.free(entries);
    defer for (entries) |entry| entry.delete();
    var numeric: std.ArrayList(f64) = .empty;
    defer numeric.deinit(allocator);
    var adaptive = false;
    for (entries) |entry| {
        var fields = entry.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        const code = (fields.get("versionedMaterialCode") orelse return error.InvalidPrintSettingCatalog).toString(allocator);
        defer allocator.free(code);
        if (!std.mem.eql(u8, code, material)) continue;
        if ((fields.get("isAdaptiveThickness") orelse return error.InvalidPrintSettingCatalog).toBool()) {
            adaptive = true;
        } else {
            const value = (fields.get("layerThicknessAsDouble") orelse return error.InvalidPrintSettingCatalog).toDouble();
            if (!std.math.isFinite(value) or value <= 0) return error.InvalidNativeLayerThickness;
            if (std.mem.indexOfScalar(f64, numeric.items, value) == null) try numeric.append(allocator, value);
        }
    }
    std.mem.sort(f64, numeric.items, {}, descending);
    const model = try selections.createThickness(parent);
    errdefer model.object.delete();
    for (numeric.items, 0..) |value, index| {
        const card = try cards.create(model.object, .{ .mm = value });
        const title = try thicknessTitle(value);
        defer allocator.free(title);
        try card.text(.title, title);
        try card.text(.icon, thicknessIcon(value));
        if (numeric.items.len >= 3 and (index == 0 or index == numeric.items.len - 1)) {
            const description = translate(if (index == 0) "Fastest" else "Finest Features");
            defer allocator.free(description);
            try card.text(.description, description);
        }
        try model.add(card);
    }
    if (adaptive) {
        const card = try cards.create(model.object, .adaptive);
        const title = translate("Adaptive");
        defer allocator.free(title);
        const description = translate("Varies layer thickness according to part geometry");
        defer allocator.free(description);
        try card.text(.title, title);
        try card.text(.description, description);
        try card.text(.icon, "qrc:/lib/UI/icons/JobSetup/thickness_adaptive.svg");
        try model.add(card);
    }
    if (incoming) |wanted| for (model.cards.items) |card| {
        if (card.choice.?.thickness.eql(wanted)) {
            model.selected = .{ .thickness = wanted };
            break;
        }
    };
    // The desktop repairs a missing/unsupported selection with the numeric
    // thickness closest to 0.1 mm. Adaptive is retained only when requested.
    if (model.selected == null and numeric.items.len != 0) {
        var closest = numeric.items[0];
        for (numeric.items[1..]) |value| if (@abs(value - 0.1) < @abs(closest - 0.1)) {
            closest = value;
        };
        model.selected = .{ .thickness = .{ .mm = closest } };
    }
    return model;
}
fn descending(_: void, left: f64, right: f64) bool {
    return left > right;
}
fn translate(text: [:0]const u8) []const u8 {
    return qt.QCoreApplication.translate(allocator, "PreForm::UI::JobSetup::LayerThicknessStep", text);
}
fn thicknessTitle(value: f64) ![]const u8 {
    const locale = qt.QLocale.new();
    defer locale.delete();
    const number = locale.toString32(allocator, value, 'f', 3);
    defer allocator.free(number);
    const unit = qt.QCoreApplication.translate(allocator, "PreForm::UI::UnitLabels", "mm");
    defer allocator.free(unit);
    return std.mem.concat(allocator, u8, &.{ number, "\u{a0}", unit });
}
fn thicknessIcon(value: f64) []const u8 {
    const examples = .{ .{ 0.16, "160" }, .{ 0.1, "100" }, .{ 0.05, "50" }, .{ 0.025, "25" } };
    var distance: f64 = std.math.inf(f64);
    var icon: []const u8 = undefined;
    inline for (examples) |example| {
        const candidate = @abs(value - example[0]);
        if (candidate < distance) {
            distance = candidate;
            icon = "qrc:/lib/UI/icons/JobSetup/thickness_" ++ example[1] ++ ".svg";
        }
    }
    return icon;
}
pub fn parseThickness(value: qt.QVariant) !?cards.Thickness {
    if (!value.isValid() or value.isNull()) return null;
    if (value.typeId() == Type.QString) {
        const text = value.toString(allocator);
        defer allocator.free(text);
        if (std.mem.eql(u8, text, "ADAPTIVE")) return .adaptive;
        return error.InvalidLayerThicknessChoice;
    }
    switch (value.typeId()) {
        Type.Double, Type.Float, Type.Int, Type.UInt, Type.LongLong, Type.ULongLong => {},
        else => return error.InvalidLayerThicknessChoice,
    }
    const number = value.toDouble();
    if (!std.math.isFinite(number) or number <= 0) return error.InvalidLayerThicknessChoice;
    return .{ .mm = number };
}
const Factory = struct {
    object: qt.QObject,
    message: []const u8 = "",
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const changed = builder.addSignal("errorChanged()");
        changed.delete();
        const property = builder.addProperty32("error", "QString", 0);
        property.setReadable(true);
        property.setWritable(false);
        property.delete();
        const method = builder.addMethod2("thicknesses(QVariant,QString,QVariant)", "QObject*");
        method.delete();
        const settings = builder.addMethod2("printSettings(QVariantMap,QObject*,bool)", "QObject*");
        settings.delete();
        const selected = builder.addMethod2("selectedPrintSetting(QObject*)", "QObject*");
        selected.delete();
        inline for (.{ "seamline(bool)", "optionCard(int)", "applyPrintOptions(QObject*,QObject*,QVariant)" }) |signature| {
            const operation = builder.addMethod2(signature, "QObject*");
            operation.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Factory {
        const self = try allocator.create(Factory);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }
    fn setError(self: *Factory, message: []const u8) void {
        if (std.mem.eql(u8, self.message, message)) return;
        self.message = message;
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    fn make(self: *Factory, args: qml.Args) !*selections.Selection {
        const material = qml.variant(Type.QString, args[2].?);
        defer material.delete();
        const code = material.toString(allocator);
        defer allocator.free(code);
        const selected = try parseThickness(.{ .ptr = @ptrCast(args[3].?) });
        return thicknesses(self.object, .{ .ptr = @ptrCast(args[1].?) }, code, selected);
    }
    fn invoke(self: *Factory, index: i32, args: qml.Args) !?*anyopaque {
        if (index == 1) return @ptrCast((try self.make(args)).object.ptr);
        const settings = @import("print/settings.zig");
        if (index == 2) {
            const identifier = qml.variant(Type.QVariantMap, args[1].?);
            defer identifier.delete();
            return @ptrCast((try settings.create(self.object, identifier, qml.arg(?*anyopaque, args, 2).*, qml.arg(bool, args, 3).*)).object.ptr);
        }
        const options = @import("print/options.zig");
        if (index == 4) return @ptrCast((try options.seamline(self.object, if (qml.arg(bool, args, 1).*) .minimize else .center)).object.ptr);
        if (index == 5) {
            const kind: options.Kind = switch (qml.arg(i32, args, 1).*) {
                0 => .job_label,
                1 => .bp2,
                2 => .timelapse,
                else => return error.InvalidPrintOptionCard,
            };
            return @ptrCast((try options.optionCard(self.object, kind)).object.ptr);
        }
        if (index == 6) {
            const model_pointer = qml.arg(?*anyopaque, args, 2).* orelse return error.ExpectedJobSetupSelectionModel;
            const model = try selections.from(.{ .ptr = @ptrCast(model_pointer) });
            const input = qt.QVariant{ .ptr = @ptrCast(args[3].?) };
            const timelapse: ?bool = if (!input.isValid() or input.isNull()) null else if (input.typeId() == Type.Bool) input.toBool() else return error.ExpectedTimelapseBoolean;
            return try options.apply(qml.arg(?*anyopaque, args, 1).*, try options.selected(model), timelapse, false);
        }
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.ExpectedJobSetupSelectionModel;
        const model = try selections.from(.{ .ptr = @ptrCast(pointer) });
        return settings.snapshot(model);
    }
    pub fn dispatch(self: *Factory, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            const value = qt.QVariant.new24(self.message);
            defer value.delete();
            qt.QMetaType.destruct(Type.QString, args[0].?);
            _ = qt.QMetaType.construct(Type.QString, args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod and index >= 1 and index <= 6) {
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
            const result = self.invoke(index, args) catch |failure| {
                self.setError(@errorName(failure));
                return;
            };
            self.setError("");
            if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = result else if (index == 3 or index == 6) if (result) |pointer| (qt.QObject{ .ptr = @ptrCast(pointer) }).delete();
        }
    }
};
