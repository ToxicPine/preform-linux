//! Original section presentation over controller-owned steps and their summaries.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const steps = @import("step.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Section);
const Type = qt.qmetatype_enums.Type;
const Signal = enum(i32) { selectionsChanged, stepsChanged };
const Field = enum(i32) { title, summaryText, stepList };
const Entry = struct {
    object: qt.QObject,
    connections: [2]qt.QMetaObject__Connection,

    fn disconnect(self: Entry) void {
        for (self.connections) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
    }
};

pub fn register() !void {
    try steps.register();
    try Object.registerUncreatable("UI.JobSetup", "JobSetupSection");
}
pub fn from(object: qt.QObject) !*Section {
    if (!object.inherits("JobSetupSection")) return error.ExpectedJobSetupSection;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, title: qt.QVariant, members: qt.QVariant) !*Section {
    if (title.typeId() != Type.QString) return error.ExpectedJobSetupSectionTitle;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    self.title.delete();
    self.title = qt.QVariant.new3(title);
    try self.setSteps(members);
    return self;
}

pub const Section = struct {
    object: qt.QObject,
    title: qt.QVariant,
    members: std.ArrayList(Entry) = .empty,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "selectionsChanged()", "stepsChanged()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        const destroyed = builder.addSlot("stepDestroyed(QObject*)");
        destroyed.setAccess(qt.qmetaobject_enums.Access.Private);
        destroyed.delete();
        inline for (.{ .{ "title", "QString", -1 }, .{ "summaryText", "QString", 0 }, .{ "stepList", "QVariantList", 1 } }) |field| {
            const property = builder.addProperty32(field[0], field[1], field[2]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(field[2] < 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Section {
        const self = try allocator.create(Section);
        self.* = .{ .object = object, .title = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Section) void {
        for (self.members.items) |entry| entry.disconnect();
        self.members.deinit(allocator);
        self.title.delete();
        allocator.destroy(self);
    }
    fn emit(self: *Section, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    pub fn setSteps(self: *Section, input: qt.QVariant) !void {
        if (input.typeId() != Type.QVariantList) return error.ExpectedJobSetupStepList;
        const values = input.toList(allocator);
        defer allocator.free(values);
        defer for (values) |value| value.delete();
        var next: std.ArrayList(Entry) = .empty;
        errdefer next.deinit(allocator);
        try next.ensureTotalCapacity(allocator, values.len);
        for (values) |value| {
            const copy = qt.QVariant.new3(value);
            defer copy.delete();
            if (!copy.convert2(Type.QObjectStar)) return error.ExpectedJobSetupStep;
            const pointer = @as(*const ?*anyopaque, @ptrCast(@alignCast(copy.constData().?))).* orelse return error.ExpectedJobSetupStep;
            const object = qt.QObject{ .ptr = @ptrCast(pointer) };
            _ = try steps.from(object);
            for (next.items) |previous| if (previous.object.ptr == object.ptr) return error.DuplicateJobSetupStep;
            next.appendAssumeCapacity(.{ .object = object, .connections = undefined });
        }
        const same = blk: {
            if (next.items.len != self.members.items.len) break :blk false;
            for (next.items, self.members.items) |left, right| if (left.object.ptr != right.object.ptr) break :blk false;
            break :blk true;
        };
        if (same) {
            next.deinit(allocator);
            return;
        }
        for (next.items) |*entry| entry.connections = .{
            qt.QObject.connect(entry.object, "2summaryChanged()", self.object, "2selectionsChanged()"),
            qt.QObject.connect(entry.object, "2destroyed(QObject*)", self.object, "1stepDestroyed(QObject*)"),
        };
        for (self.members.items) |entry| entry.disconnect();
        self.members.deinit(allocator);
        self.members = next;
        self.emit(.stepsChanged);
        self.emit(.selectionsChanged);
    }
    fn summary(self: *Section) !qt.QVariant {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(allocator);
        for (self.members.items, 0..) |entry, index| {
            if (index != 0) try text.appendSlice(allocator, ", ");
            const value = (try steps.from(entry.object)).summary.toString(allocator);
            defer allocator.free(value);
            try text.appendSlice(allocator, value);
        }
        return qt.QVariant.new24(text.items);
    }
    fn list(self: *Section) !qt.QVariant {
        const values = try allocator.alloc(qt.QVariant, self.members.items.len);
        defer allocator.free(values);
        for (self.members.items, values) |*entry, *value| value.* = qml.variant(Type.QObjectStar, @ptrCast(&entry.object.ptr));
        defer for (values) |value| value.delete();
        return qt.QVariant.new20(values);
    }
    pub fn dispatch(self: *Section, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = switch (std.enums.fromInt(Field, index) orelse return) {
                .title => qt.QVariant.new3(self.title),
                .summaryText => try self.summary(),
                .stepList => try self.list(),
            };
            defer value.delete();
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) {
            if (std.enums.fromInt(Signal, index)) |signal| self.emit(signal) else if (index == 2) {
                const pointer = qml.arg(?*anyopaque, args, 1).*;
                for (self.members.items, 0..) |entry, position| if (@as(?*anyopaque, @ptrCast(entry.object.ptr)) == pointer) {
                    entry.disconnect();
                    _ = self.members.orderedRemove(position);
                    self.emit(.stepsChanged);
                    self.emit(.selectionsChanged);
                    break;
                };
            }
        }
    }
};
