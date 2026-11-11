//! Category snapshots and the original material selection/commit interface.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const material = @import("card.zig");
const groups = @import("group.zig");
const versions = @import("version.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Selection);
const CategoryObject = qml.Object(Category);
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;

pub fn register() !void {
    try CategoryObject.registerUncreatable("UI.JobSetup", "MaterialCategoryModel");
    try Object.registerUncreatable("UI.JobSetup", "MaterialSelectionModel");
}
pub fn from(object: qt.QObject) !*Selection {
    if (!object.inherits("MaterialSelectionModel")) return error.ExpectedMaterialSelection;
    return Object.from(object);
}

/// Names, card presentation and eligibility are explicit upstream policy inputs.
/// Snapshot every card so the model's QObject ownership does not adopt callers.
pub fn create(parent: qt.QObject, input: qt.QVariant, selected: qt.QVariant) !*Selection {
    const self = try createEmpty(parent, selected);
    errdefer self.object.delete();
    const entries = input.toList(allocator);
    defer allocator.free(entries);
    defer for (entries) |entry| entry.delete();
    for (entries) |entry| {
        var fields = entry.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        if (fields.count() != 2) return error.InvalidMaterialCategory;
        const name = fields.get("categoryName") orelse return error.InvalidMaterialCategory;
        const cards = fields.get("cardModels") orelse return error.InvalidMaterialCategory;
        if (name.typeId() != Type.QString or cards.typeId() != Type.QVariantList) return error.InvalidMaterialCategory;
        const category = try self.addCategory(name);
        const sources = cards.toList(allocator);
        defer allocator.free(sources);
        defer for (sources) |source| source.delete();
        for (sources) |source| {
            const value = qt.QVariant.new3(source);
            defer value.delete();
            if (!value.convert2(Type.QObjectStar)) return error.ExpectedMaterialCard;
            const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).* orelse return error.ExpectedMaterialCard;
            const original = try material.from(.{ .ptr = @ptrCast(pointer) });
            try category.addSnapshot(original, self.code);
        }
    }
    return self;
}
/// Build category snapshots directly without converting native objects to maps.
pub fn createEmpty(parent: qt.QObject, selected: qt.QVariant) !*Selection {
    const object = try Object.create(parent);
    const self = Object.from(object);
    const text = selected.toString(allocator);
    defer allocator.free(text);
    if (text.len > 0) self.code = qt.QVariant.new3(selected);
    return self;
}
fn setCardCode(card: *material.Card, code: qt.QVariant) !bool {
    if (card.group != null) return (try groups.from(card.base.object)).selectCode(code);
    for (card.versions.items, 0..) |version, index| if (versions.sameCode(version.code, code)) {
        card.setIndex(@intCast(index));
        return true;
    };
    return false;
}
fn appendObject(values: *std.ArrayList(qt.QVariant), object: qt.QObject) !void {
    const value = qml.variant(Type.QObjectStar, @ptrCast(&object.ptr));
    errdefer value.delete();
    try values.append(allocator, value);
}
fn writeList(args: qml.Args, values: []qt.QVariant) void {
    const result = qt.QVariant.new20(values);
    defer result.delete();
    qt.QMetaType.destruct(Type.QVariantList, args[0].?);
    _ = qt.QMetaType.construct(Type.QVariantList, args[0].?, result.constData());
}
fn emitVersion(comptime Backend: type, object: qt.QObject, index: i32, pointer: ?*anyopaque) void {
    var value = pointer;
    var arguments = [_]?*anyopaque{ null, @ptrCast(&value) };
    qml.Object(Backend).emit(object, index, &arguments);
}

pub const Category = struct {
    object: qt.QObject,
    name: qt.QVariant,
    cards: std.ArrayList(*material.Card) = .empty,
    pub fn addSnapshot(self: *Category, original: *material.Card, selected: ?qt.QVariant) !void {
        const snapshot = if (original.group != null)
            &(try groups.clone(self.object, try groups.from(original.base.object))).base
        else
            try material.clone(self.object, original);
        errdefer snapshot.base.object.delete();
        if (selected) |code| _ = try setCardCode(snapshot, code);
        try self.cards.append(allocator, snapshot);
    }
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("versionSelected(MaterialVersionModel*)");
        signal.delete();
        const slot = builder.addSlot("onVersionSelected(MaterialVersionModel*)");
        slot.delete();
        inline for (.{ .{ "cardModels", "QVariantList" }, .{ "categoryName", "QString" } }) |field| {
            const property = builder.addProperty(field[0], field[1]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Category {
        const self = try allocator.create(Category);
        self.* = .{ .object = object, .name = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Category) void {
        self.name.delete();
        self.cards.deinit(allocator);
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Category, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.InvokeMetaMethod and (index == 0 or index == 1)) {
            emitVersion(Category, self.object, 0, qml.arg(?*anyopaque, args, 1).*);
        } else if (call == Call.ReadProperty and index == 0) {
            var values: std.ArrayList(qt.QVariant) = .empty;
            defer values.deinit(allocator);
            defer for (values.items) |value| value.delete();
            for (self.cards.items) |card| try appendObject(&values, card.base.object);
            writeList(args, values.items);
        } else if (call == Call.ReadProperty and index == 1) {
            qt.QMetaType.destruct(Type.QString, args[0].?);
            _ = qt.QMetaType.construct(Type.QString, args[0].?, self.name.constData());
        }
    }
};

pub const Selection = struct {
    object: qt.QObject,
    categories: std.ArrayList(*Category) = .empty,
    code: ?qt.QVariant = null,
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "cardsSelectionChanged()", "versionSelected(MaterialVersionModel*)", "cardClicked()", "forceRefresh()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ .{ "qml_isCardSelected(MaterialCardModel*)", "bool" }, .{ "qml_isGroupCardSelected(MaterialGroupCardModel*)", "bool" }, .{ "qml_selectMaterial(MaterialCardModel*)", "void" }, .{ "qml_selectGroup(MaterialGroupCardModel*)", "void" }, .{ "qml_selectVersion(MaterialCardModel*,MaterialVersionModel*)", "void" }, .{ "qml_forceRefresh()", "void" } }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
        inline for (.{ "categoryModels", "listModels" }) |name| {
            const property = builder.addProperty(name, "QVariantList");
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Selection {
        const self = try allocator.create(Selection);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Selection) void {
        if (self.code) |code| code.delete();
        self.categories.deinit(allocator);
        allocator.destroy(self);
    }
    pub fn addCategory(self: *Selection, name: qt.QVariant) !*Category {
        const object = try CategoryObject.create(self.object);
        errdefer object.delete();
        const category = CategoryObject.from(object);
        category.name.delete();
        category.name = qt.QVariant.new3(name);
        try self.categories.append(allocator, category);
        const connection = qt.QObject.connect(self.object, "2versionSelected(MaterialVersionModel*)", object, "1onVersionSelected(MaterialVersionModel*)");
        connection.delete();
        return category;
    }
    pub fn selectedCode(self: *Selection) qt.QVariant {
        return if (self.code) |code| qt.QVariant.new3(code) else qt.QVariant.new24("");
    }
    pub fn materialName(self: *Selection, code: qt.QVariant) !?qt.QVariant {
        const version = try self.findVersion(code) orelse return null;
        return qt.QVariant.new3(version.material_name);
    }
    pub fn materialNameWithVersion(self: *Selection, code: qt.QVariant) !?qt.QVariant {
        const version = try self.findVersion(code) orelse return null;
        return qt.QVariant.new3(version.full_name);
    }
    fn findVersion(self: *Selection, code: qt.QVariant) !?*versions.Version {
        for (self.categories.items) |category| for (category.cards.items) |card| {
            if (card.group != null) {
                const group = try groups.from(card.base.object);
                for (group.shades.items) |shade| for (shade.versions.items) |version| {
                    if (versions.sameCode(version.code, code)) return version;
                };
            } else {
                for (card.versions.items) |version| {
                    if (versions.sameCode(version.code, code)) return version;
                }
            }
        };
        return null;
    }
    fn emit(self: *Selection, index: i32) void {
        var arguments = [_]?*anyopaque{null};
        Object.emit(self.object, index, &arguments);
    }
    fn commit(self: *Selection, version: *versions.Version) void {
        const changed = if (self.code) |code| !versions.sameCode(code, version.code) else true;
        if (changed) {
            const next = qt.QVariant.new3(version.code);
            if (self.code) |code| code.delete();
            self.code = next;
            self.emit(0);
        }
        self.emit(2);
    }
    fn isSelected(self: *Selection, card: *material.Card, group: bool) !bool {
        const code = self.code orelse return false;
        if (group) {
            if (card.group == null) return false;
            return (try groups.from(card.base.object)).containsCode(code);
        }
        const candidates = if (card.group != null) (try groups.from(card.base.object)).currentVersions() else card.versions.items;
        for (candidates) |version| if (versions.sameCode(code, version.code)) return true;
        return false;
    }
    fn cardArg(args: qml.Args) ?*material.Card {
        const pointer = qml.arg(?*anyopaque, args, 1).* orelse return null;
        return material.from(.{ .ptr = @ptrCast(pointer) }) catch null;
    }
    pub fn dispatch(self: *Selection, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty and (index == 0 or index == 1)) {
            var values: std.ArrayList(qt.QVariant) = .empty;
            defer values.deinit(allocator);
            defer for (values.items) |value| value.delete();
            for (self.categories.items) |category| {
                if (index == 0) try appendObject(&values, category.object) else for (category.cards.items) |card| try appendObject(&values, card.base.object);
            }
            writeList(args, values.items);
        } else if (call == Call.InvokeMetaMethod) switch (index) {
            0, 2, 3 => self.emit(index),
            1 => emitVersion(Selection, self.object, 1, qml.arg(?*anyopaque, args, 1).*),
            4, 5 => {
                const card = cardArg(args);
                if (args[0] != null) qml.arg(bool, args, 0).* = if (card) |value| try self.isSelected(value, index == 5) else false;
            },
            6, 7 => if (cardArg(args)) |card| {
                if (index == 7 and card.group == null) return;
                self.commit(card.selected());
            },
            8 => if (cardArg(args)) |card| {
                const pointer = qml.arg(?*anyopaque, args, 2).* orelse return;
                const version = versions.from(.{ .ptr = @ptrCast(pointer) }) catch return;
                if (card.group != null) {
                    var found = false;
                    for (card.versions.items, 0..) |candidate, position| if (candidate.number.eql(version.number)) {
                        card.setIndex(@intCast(position));
                        found = true;
                        break;
                    };
                    if (!found) return;
                } else if (!try setCardCode(card, version.code)) return;
                const selected = card.selected();
                self.commit(selected);
                emitVersion(Selection, self.object, 1, if (card.group != null) @ptrCast(selected.object.ptr) else pointer);
            },
            9 => self.emit(3),
            else => {},
        };
    }
};
