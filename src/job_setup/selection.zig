//! Original generic selection interface and its real Qt thickness-model subtype.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const cards = @import("card.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Selection);
const ThicknessObject = qml.Object(ThicknessSelection);
const Call = qt.qobjectdefs_enums.Call;

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "GenericJobSetupSelectionModel");
    try ThicknessObject.registerUncreatable("UI.JobSetup", "LayerThicknessSelectionModel");
}

pub fn create(parent: ?qt.QObject) !*Selection {
    return Object.from(try Object.create(parent));
}

pub fn from(object: qt.QObject) !*Selection {
    if (!object.inherits(Selection.qt_class_name)) return error.ExpectedJobSetupSelectionModel;
    return Object.from(object);
}

pub fn createThickness(parent: qt.QObject) !*Selection {
    const object = try ThicknessObject.create(parent);
    return &ThicknessObject.from(object).base;
}

/// Preserve models retained by animated QML content. A model never exposed to
/// QML can be released immediately; the current model stays parent-owned.
pub fn retire(model: ?*Selection, exposed: bool) void {
    if (model) |value| if (exposed) {
        value.object.setParent(qt.QObject{ .ptr = null });
        qt.QJSEngine.setObjectOwnership(value.object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    } else value.object.delete();
}

pub const Selection = struct {
    pub const qt_class_name = "PreForm::UI::JobSetup::GenericJobSetupSelectionModelBase";
    object: qt.QObject,
    cards: std.ArrayList(*cards.Card) = .empty,
    selected: ?cards.Choice = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "selectionChanged()", "cardClicked()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ .{ "qml_isCardSelected(" ++ cards.Card.pointer_name ++ ")", "bool" }, .{ "qml_selectCard(" ++ cards.Card.pointer_name ++ ")", "void" } }, 0..) |entry, index| {
            const method = builder.addMethod2(entry[0], entry[1]);
            if (index == 0) method.setConst();
            method.setParameterNames(allocator, &.{"card"});
            method.delete();
        }
        const property = builder.addProperty("cardList", "QVariantList");
        property.setReadable(true);
        property.setWritable(false);
        property.setConstant(true);
        property.setEnumOrFlag(true);
        property.setDesignable(true);
        property.setStored(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Selection {
        const self = try allocator.create(Selection);
        self.* = .{ .object = object };
        return self;
    }
    fn release(self: *Selection) void {
        // Qt owns the child card objects. Their destruction handlers own their
        // states even when the containing QML wrapper has already been released.
        self.cards.deinit(allocator);
    }
    pub fn deinit(self: *Selection) void {
        self.release();
        allocator.destroy(self);
    }
    pub fn add(self: *Selection, card: *cards.Card) !void {
        try self.cards.append(allocator, card);
    }
    fn find(self: *Selection, pointer: ?*anyopaque) ?cards.Choice {
        for (self.cards.items) |card| if (@as(?*anyopaque, @ptrCast(card.object.ptr)) == pointer) return card.choice;
        return null;
    }
    fn isSelected(self: *Selection, value: cards.Choice) !bool {
        return if (self.selected) |selected| try selected.eql(value) else false;
    }
    fn emit(self: *Selection, index: i32) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, index, &args);
    }
    pub fn dispatch(self: *Selection, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty and index == 0) {
            const values = try allocator.alloc(qt.QVariant, self.cards.items.len);
            defer allocator.free(values);
            for (self.cards.items, values) |card, *value| value.* = qml.variant(qt.qmetatype_enums.Type.QObjectStar, @ptrCast(&card.object.ptr));
            defer for (values) |value| value.delete();
            const result = qt.QVariant.new20(values);
            defer result.delete();
            try qml.store(args[0], qt.qmetatype_enums.Type.QVariantList, result);
        } else if (call == Call.InvokeMetaMethod and (index == 2 or index == 3)) {
            const value = self.find(qml.arg(?*anyopaque, args, 1).*);
            if (index == 2) {
                if (args[0] != null) qml.arg(bool, args, 0).* = if (value) |choice| try self.isSelected(choice) else false;
            } else if (value) |choice| {
                if (!try self.isSelected(choice)) {
                    self.selected = choice;
                    self.emit(0);
                }
                // Repeated clicks are still clicks, but do not change selection.
                self.emit(1);
            }
        }
    }
};

const ThicknessSelection = struct {
    // The base is first so its Qt dispatcher sees the same state prefix.
    base: Selection,
    pub const Base = Object;
    pub fn describe(_: qt.QMetaObjectBuilder) void {}
    pub fn init(object: qt.QObject) !*ThicknessSelection {
        const self = try allocator.create(ThicknessSelection);
        self.* = .{ .base = .{ .object = object } };
        return self;
    }
    pub fn deinit(self: *ThicknessSelection) void {
        self.base.release();
        allocator.destroy(self);
    }
    pub fn dispatch(_: *ThicknessSelection, _: i32, _: i32, _: qml.Args) !void {}
};
