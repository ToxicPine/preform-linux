//! Native material identity and labels used by the original version selector.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Version);
const Type = qt.qmetatype_enums.Type;
pub const Number = extern struct {
    major: u64,
    minor: u64,
    pub fn eql(self: Number, other: Number) bool {
        return self.major == other.major and self.minor == other.minor;
    }
    pub fn lessThan(_: void, self: Number, other: Number) bool {
        return self.major < other.major or (self.major == other.major and self.minor < other.minor);
    }
};
extern fn preform_material_version_label(usize, *const anyopaque, *Number, *anyopaque, *anyopaque) callconv(.c) c_int;

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "MaterialVersionModel");
}

pub fn from(object: qt.QObject) !*Version {
    if (!object.inherits("MaterialVersionModel")) return error.ExpectedMaterialVersion;
    return Object.from(object);
}

pub fn clone(parent: qt.QObject, source: *Version) !*Version {
    const self = Object.from(try Object.create(parent));
    self.code.delete();
    self.label.delete();
    self.material_name.delete();
    self.full_name.delete();
    self.code = qt.QVariant.new3(source.code);
    self.label = qt.QVariant.new3(source.label);
    self.material_name = qt.QVariant.new3(source.material_name);
    self.full_name = qt.QVariant.new3(source.full_name);
    self.number = source.number;
    return self;
}

pub fn sameCode(a: qt.QVariant, b: qt.QVariant) bool {
    const meta = qt.QMetaType.new4(Type.QString);
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}

/// Read the full native identity, including minor material versions. Neither
/// the print-setting revision nor an inferred numeric suffix supplies the label.
pub fn create(parent: qt.QObject, source: ?*anyopaque) !*Version {
    const pointer = source orelse return error.ExpectedNativePrintSetting;
    const profile = qt.QObject{ .ptr = @ptrCast(pointer) };
    if (!profile.inherits("PreForm::PrintSettings::QmlPrintSetting")) return error.ExpectedNativePrintSetting;
    const library = try native_context.library();
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    if (preform_material_version_label(library.base, pointer, &self.number, self.label.data().?, diagnostic.data().?) != 1)
        return error.NativeMaterialVersionFailed;
    const code = profile.property("versionedMaterialCode");
    defer code.delete();
    if (code.typeId() != Type.QString) return error.ExpectedNativeMaterialCode;
    self.code.delete();
    self.code = qt.QVariant.new3(code);
    const name = profile.property("materialName");
    defer name.delete();
    if (name.typeId() != Type.QString) return error.ExpectedNativeMaterialName;
    self.material_name.delete();
    self.material_name = qt.QVariant.new3(name);
    const full_name = profile.property("materialNameWithVersion");
    defer full_name.delete();
    if (full_name.typeId() != Type.QString) return error.ExpectedNativeMaterialName;
    self.full_name.delete();
    self.full_name = qt.QVariant.new3(full_name);
    return self;
}

pub const Version = struct {
    object: qt.QObject,
    // Internal selection identity; only versionString is part of the original
    // QObject contract. The retained values do not borrow the source wrapper.
    code: qt.QVariant,
    label: qt.QVariant,
    material_name: qt.QVariant,
    full_name: qt.QVariant,
    number: Number = .{ .major = 0, .minor = 0 },

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const property = builder.addProperty("versionString", "QString");
        property.setReadable(true);
        property.setWritable(false);
        property.setConstant(true);
        property.delete();
    }
    pub fn init(object: qt.QObject) !*Version {
        const self = try allocator.create(Version);
        self.* = .{ .object = object, .code = qt.QVariant.new24(""), .label = qt.QVariant.new24(""), .material_name = qt.QVariant.new24(""), .full_name = qt.QVariant.new24("") };
        return self;
    }
    pub fn deinit(self: *Version) void {
        self.code.delete();
        self.label.delete();
        self.material_name.delete();
        self.full_name.delete();
        allocator.destroy(self);
    }
    pub fn dispatch(self: *Version, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty and index == 0) {
            qt.QMetaType.destruct(Type.QString, args[0].?);
            _ = qt.QMetaType.construct(Type.QString, args[0].?, self.label.constData());
        }
    }
};
