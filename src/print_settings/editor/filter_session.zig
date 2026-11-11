//! The original process-local memory of the latest active profile's filters.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const abi = @import("../../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Session);
const Type = qt.qmetatype_enums.Type;
const Method = enum(i32) { hasStoredFilter, storedPrinterTypeFilter, storedMaterialFilter, storeFilter };

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "PrintSettingsFilterSession");
    const instance = try Object.create(null);
    errdefer instance.delete();
    if (abi.preform_register_native_singleton("PrintSettings.Editor", "PrintSettingsFilterSession", @ptrCast(instance.ptr), null) < 0)
        return error.EditorFilterSessionRegistrationFailed;
    return instance;
}

pub const Session = struct {
    pub const qt_class_name = "PreForm::PrintSettings::Editor::PrintSettingsFilterSession";
    object: qt.QObject,
    id: ?qt.QVariant = null,
    printer: qt.QVariant,
    material: qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const item = switch (method) {
                .hasStoredFilter => builder.addMethod2("hasStoredFilter(QUuid)", "bool"),
                .storeFilter => builder.addMethod2("storeFilter(QUuid,QString,QString)", "void"),
                else => builder.addMethod2(@tagName(method) ++ "()", "QString"),
            };
            if (method != .storeFilter) item.setConst();
            if (method == .hasStoredFilter) item.setParameterNames(allocator, &.{"activePrintSettingId"});
            if (method == .storeFilter) item.setParameterNames(allocator, &.{ "activePrintSettingId", "printerTypeFilter", "materialFilter" });
            item.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Session {
        const self = try allocator.create(Session);
        self.* = .{ .object = object, .printer = qt.QVariant.new24(""), .material = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Session) void {
        if (self.id) |value| value.delete();
        self.printer.delete();
        self.material.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Session, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .hasStoredFilter => {
                const value = qml.variant(Type.QUuid, args[1].?);
                defer value.delete();
                const meta = value.metaType();
                defer meta.delete();
                if (args[0]) |result| @as(*bool, @ptrCast(result)).* = if (self.id) |stored| meta.equals(stored.constData(), value.constData()) else false;
            },
            .storeFilter => {
                const id = qml.variant(Type.QUuid, args[1].?);
                const printer = qml.variant(Type.QString, args[2].?);
                const material = qml.variant(Type.QString, args[3].?);
                if (self.id) |old| old.delete();
                self.printer.delete();
                self.material.delete();
                self.id = id;
                self.printer = printer;
                self.material = material;
            },
            .storedPrinterTypeFilter, .storedMaterialFilter => |method| {
                if (args[0]) |result| {
                    const value = if (method == .storedPrinterTypeFilter) self.printer else self.material;
                    qt.QMetaType.destruct(Type.QString, result);
                    _ = qt.QMetaType.construct(Type.QString, result, value.constData());
                }
            },
        }
    }
};
