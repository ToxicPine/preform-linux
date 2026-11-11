//! Desktop editor preferences, using the recovered upstream QSettings keys.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const abi = @import("../../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Preferences);
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const Signal = enum(i32) { tagsChanged, expandedCategoriesChanged, columnWidthsChanged };
const Method = enum(i32) {
    getTags = std.enums.values(Signal).len,
    setTags,
    isTagChecked,
    toggleTag,
    filterTags,
    getExpandedCategories,
    setExpandedCategories,
    toggleCategory,
    getNameColumnWidth,
    setNameColumnWidth,
    getDescriptionColumnWidth,
    setDescriptionColumnWidth,
    getValueColumnWidth,
    setValueColumnWidth,
    getTotalWidth,
    setTotalWidth,
};
const width_keys = .{ "nameColumnWidth", "descriptionColumnWidth", "valueColumnWidth", "totalWidth" };
extern fn preform_editor_register_tags() c_int;
extern fn preform_editor_preferences_meta(*anyopaque) c_int;
extern fn preform_editor_read_tags(*const anyopaque, *anyopaque) c_int;
extern fn preform_editor_write_tags(*const anyopaque, *anyopaque) c_int;

pub fn createSingleton() !qt.QObject {
    if (preform_editor_register_tags() <= 0) return error.EditorTagTypeRegistrationFailed;
    try Object.registerUncreatable("LibPreForm.Native", "PrintSettingsPreferencesRegistry");
    const instance = try Object.create(null);
    errdefer instance.delete();
    if (abi.preform_register_native_singleton("PrintSettings.Editor", "PreferencesRegistry", @ptrCast(instance.ptr), null) < 0)
        return error.EditorPreferencesRegistrationFailed;
    return instance;
}

pub const Preferences = struct {
    pub const qt_class_name = "PreForm::PrintSettings::Editor::PrintSettingsPreferencesRegistry";
    object: qt.QObject,
    settings: qt.QSettings,
    tags: qt.QVariant,

    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        if (preform_editor_preferences_meta(@ptrCast(meta.ptr)) != 1)
            return error.EditorPreferencesMetadataMismatch;
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |name| {
            const item = builder.addSignal(@tagName(name) ++ "()");
            item.setAccess(qt.qmetaobject_enums.Access.Private);
            item.delete();
        }
        inline for (std.enums.values(Method)) |name| {
            const signature = switch (name) {
                .getTags => "getTags()",
                .setTags => "setTags(std::unordered_set<QString>)",
                .isTagChecked, .toggleTag, .toggleCategory => @tagName(name) ++ "(QString)",
                .filterTags, .setExpandedCategories => @tagName(name) ++ "(QStringList)",
                .getExpandedCategories => "getExpandedCategories()",
                .getNameColumnWidth, .getDescriptionColumnWidth, .getValueColumnWidth, .getTotalWidth => @tagName(name) ++ "()",
                else => @tagName(name) ++ "(double)",
            };
            const result = switch (name) {
                .getTags => "std::unordered_set<QString>",
                .isTagChecked => "bool",
                .getExpandedCategories => "QStringList",
                .getNameColumnWidth, .getDescriptionColumnWidth, .getValueColumnWidth, .getTotalWidth => "double",
                else => "void",
            };
            const item = builder.addMethod2(signature, result);
            if (!std.mem.eql(u8, result, "void")) item.setConst();
            switch (name) {
                .setTags => item.setParameterNames(allocator, &.{"tags"}),
                .isTagChecked, .toggleTag => item.setParameterNames(allocator, &.{"tag"}),
                .filterTags => item.setParameterNames(allocator, &.{"tagsToKeep"}),
                .setExpandedCategories => item.setParameterNames(allocator, &.{"categories"}),
                .toggleCategory => item.setParameterNames(allocator, &.{"category"}),
                .setNameColumnWidth, .setDescriptionColumnWidth, .setValueColumnWidth, .setTotalWidth => item.setParameterNames(allocator, &.{"width"}),
                else => {},
            }
            item.delete();
        }
        inline for (.{ "tags", "expandedCategories" }, 0..) |name, index| {
            const property = builder.addProperty32(name, "QStringList", @intCast(index));
            property.setReadable(true);
            property.setWritable(true);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(index == 1);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Preferences {
        const self = try allocator.create(Preferences);
        errdefer allocator.destroy(self);
        const settings = qt.QSettings.new14(object);
        errdefer settings.delete();
        settings.beginGroup("PrintSettingsEditorPreferencesRegistry");
        const stored = settings.value2("tags");
        defer stored.delete();
        self.* = .{ .object = object, .settings = settings, .tags = try normalized(stored) };
        return self;
    }
    pub fn deinit(self: *Preferences) void {
        self.tags.delete();
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Preferences, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            const value = if (index == 0) qt.QVariant.new3(self.tags) else self.categories();
            defer value.delete();
            writeList(args, value);
        } else if (call == Call.WriteProperty) {
            const value = qml.variant(Type.QStringList, args[0].?);
            defer value.delete();
            if (index == 0) try self.setTags(value) else self.setCategories(value);
        } else if (call == Call.InvokeMetaMethod and index >= @intFromEnum(Method.getTags)) {
            const method: Method = @enumFromInt(index);
            switch (method) {
                .getTags => if (args[0]) |result| {
                    if (preform_editor_write_tags(@ptrCast(self.tags.ptr), result) != 1) return error.EditorTagConversionFailed;
                },
                .setTags => {
                    const value = qt.QVariant.new();
                    defer value.delete();
                    if (preform_editor_read_tags(args[1].?, @ptrCast(value.ptr)) != 1) return error.EditorTagConversionFailed;
                    try self.setTags(value);
                },
                .isTagChecked, .toggleTag, .toggleCategory => {
                    const input = qml.variant(Type.QString, args[1].?);
                    defer input.delete();
                    const text = input.toString(allocator);
                    defer allocator.free(text);
                    const source = if (method == .toggleCategory) self.categories() else qt.QVariant.new3(self.tags);
                    defer source.delete();
                    const values = source.toStringList(allocator);
                    defer freeStrings(values);
                    const found = contains(values, text);
                    if (method == .isTagChecked) {
                        if (args[0]) |result| @as(*bool, @ptrCast(result)).* = found;
                    } else {
                        var next: std.ArrayList([]const u8) = .empty;
                        defer next.deinit(allocator);
                        for (values) |value| if (!std.mem.eql(u8, value, text)) try next.append(allocator, value);
                        if (!found) try next.append(allocator, text);
                        const changed = qt.QVariant.new25(allocator, next.items);
                        defer changed.delete();
                        if (method == .toggleCategory) self.setCategories(changed) else try self.setTags(changed);
                    }
                },
                .filterTags => {
                    const input = qml.variant(Type.QStringList, args[1].?);
                    defer input.delete();
                    const allowed = input.toStringList(allocator);
                    defer freeStrings(allowed);
                    const values = self.tags.toStringList(allocator);
                    defer freeStrings(values);
                    var next: std.ArrayList([]const u8) = .empty;
                    defer next.deinit(allocator);
                    for (values) |value| if (contains(allowed, value)) try next.append(allocator, value);
                    const changed = qt.QVariant.new25(allocator, next.items);
                    defer changed.delete();
                    try self.setTags(changed);
                },
                .getExpandedCategories => {
                    const value = self.categories();
                    defer value.delete();
                    writeList(args, value);
                },
                .setExpandedCategories => {
                    const value = qml.variant(Type.QStringList, args[1].?);
                    defer value.delete();
                    self.setCategories(value);
                },
                else => {
                    const offset: usize = @intCast(index - @intFromEnum(Method.getNameColumnWidth));
                    const key = @as([4][]const u8, width_keys)[offset / 2];
                    const fallback = qt.QVariant.new4(0);
                    defer fallback.delete();
                    const old = self.settings.value(key, fallback);
                    defer old.delete();
                    if (offset % 2 == 0) {
                        if (args[0]) |result| @as(*f64, @ptrCast(@alignCast(result))).* = old.toDouble();
                    } else {
                        const width = qml.arg(f64, args, 1).*;
                        if (!qt.qnumeric.qFuzzyCompare(old.toDouble(), width)) {
                            const value = qt.QVariant.new9(width);
                            defer value.delete();
                            self.settings.setValue(key, value);
                            self.emit(.columnWidthsChanged);
                        }
                    }
                },
            }
        }
    }
    fn categories(self: *Preferences) qt.QVariant {
        const stored = self.settings.value2("expandedCategories");
        defer stored.delete();
        const strings = stored.toStringList(allocator);
        defer freeStrings(strings);
        return qt.QVariant.new25(allocator, strings);
    }
    fn setTags(self: *Preferences, input: qt.QVariant) !void {
        const value = try normalized(input);
        if (equal(self.tags, value)) {
            value.delete();
            return;
        }
        self.tags.delete();
        self.tags = value;
        self.settings.setValue("tags", value);
        self.emit(.tagsChanged);
    }
    fn setCategories(self: *Preferences, value: qt.QVariant) void {
        const old = self.categories();
        defer old.delete();
        if (equal(old, value)) return;
        self.settings.setValue("expandedCategories", value);
        self.emit(.expandedCategoriesChanged);
    }
    fn emit(self: *Preferences, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
};

fn normalized(value: qt.QVariant) !qt.QVariant {
    const values = value.toStringList(allocator);
    defer freeStrings(values);
    var unique: std.ArrayList([]const u8) = .empty;
    defer unique.deinit(allocator);
    for (values) |text| if (!contains(unique.items, text)) try unique.append(allocator, text);
    std.mem.sort([]const u8, unique.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return qt.QString.compare5(a, b) < 0;
        }
    }.less);
    return qt.QVariant.new25(allocator, unique.items);
}
fn freeStrings(values: []const []const u8) void {
    for (values) |value| allocator.free(value);
    allocator.free(values);
}
fn contains(values: []const []const u8, text: []const u8) bool {
    for (values) |value| if (std.mem.eql(u8, value, text)) return true;
    return false;
}
fn equal(a: qt.QVariant, b: qt.QVariant) bool {
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}
fn writeList(args: qml.Args, value: qt.QVariant) void {
    if (args[0]) |result| {
        qt.QMetaType.destruct(Type.QStringList, result);
        _ = qt.QMetaType.construct(Type.QStringList, result, value.constData());
    }
}
