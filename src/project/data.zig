//! Typed project-row QObjects; Qt owns their bindable property storage.
const qt = @import("libqt6zig");
extern fn preform_project_data_register(qt.QMetaObject) callconv(.c) c_int;
extern fn preform_project_data_create([*:0]const u8, ?*anyopaque) callconv(.c) ?*anyopaque;
extern fn preform_project_data_assign(qt.QObject, *const anyopaque) callconv(.c) c_int;
extern fn preform_project_data_value(qt.QObject, qt.QVariant) callconv(.c) c_int;

pub const Kind = enum {
    volume,
    item,
    edit,

    pub fn className(self: Kind) [:0]const u8 {
        return switch (self) {
            .volume => "PreForm::UI::BuildVolumeDisplayData",
            .item => "PreForm::UI::SceneItemDisplayData",
            .edit => "PreForm::UI::MeshEditDisplayData",
        };
    }
};

pub fn register(core: qt.QMetaObject) !void {
    if (preform_project_data_register(core) != 1) return error.ProjectDataRegistrationFailed;
}

pub fn create(kind: Kind, parent: ?qt.QObject) !qt.QObject {
    const pointer = preform_project_data_create(kind.className(), if (parent) |object| @ptrCast(object.ptr) else null) orelse return error.ProjectDataCreationFailed;
    return .{ .ptr = @ptrCast(pointer) };
}

pub fn assign(object: qt.QObject, fields: qt.QVariant) !void {
    if (fields.typeId() != qt.qmetatype_enums.Type.QVariantMap) return error.ExpectedProjectDataFields;
    if (preform_project_data_assign(object, fields.constData().?) != 1) return error.InvalidProjectDataUpdate;
}

pub fn value(object: qt.QObject) !qt.QVariant {
    const result = qt.QVariant.new();
    errdefer result.delete();
    if (preform_project_data_value(object, result) != 1) return error.ExpectedProjectDisplayData;
    return result;
}
