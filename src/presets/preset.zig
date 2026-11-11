//! Desktop preset objects built from resolved documents and native profiles.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const profiles = @import("../print_settings/resolver.zig");
const support = @import("support.zig");
const json = @import("../native/json_validator.zig");
const documents = @import("document.zig");
const resolution = @import("resolution.zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const PresetObject = qml.Object(Preset);
const ResultObject = qml.Object(CreationResult);
pub const class_name = "PreForm::Presets::QmlPreset";
pub const pointer_name = class_name ++ "*";
pub const result_name = "PreForm::Presets::QmlPresetCreationResult*";
pub const List = @import("../qt/object_list.zig").List(class_name);
const ValueIdentity = enum(u64) { _ };
var next_value_identity = std.atomic.Value(u64).init(1);

pub fn register() !void {
    const library = try native_context.library();
    const descriptor = @import("server_registry").objects.support_provider.pointer_meta_type;
    if (descriptor == 0 or @import("../qt/abi.zig").preform_register_meta_type(library.pointer(*const anyopaque, descriptor)) <= 0)
        return error.PresetSupportProviderTypeUnavailable;
    try PresetObject.registerUncreatable("LibPreForm.Native", "Preset");
    try PresetObject.alias("Presets", "Preset");
    try List.register();
    try ResultObject.registerUncreatable("LibPreForm.Native", "PresetCreationResult");
    try qml.Object(Factory).register("LibPreForm.Native", "PresetFactory");
}

const Map = struct {
    values: std.array_hash_map.String(qt.QVariant),

    fn init(value: qt.QVariant) !Map {
        if (value.typeId() != Type.QVariantMap) return error.UnresolvedPresetSettings;
        return .{ .values = value.toMap(allocator) };
    }

    fn deinit(self: *Map) void {
        for (self.values.keys()) |key| allocator.free(key);
        for (self.values.values()) |value| value.delete();
        self.values.deinit(allocator);
    }

    fn get(self: *const Map, key: []const u8) ?qt.QVariant {
        return self.values.get(key);
    }

    fn string(self: *const Map, key: []const u8, required: bool) !qt.QVariant {
        const value = self.get(key) orelse {
            if (required) return error.MissingPresetField;
            return qt.QVariant.new24("");
        };
        if (value.typeId() != Type.QString) return error.InvalidPresetField;
        return qt.QVariant.new3(value);
    }
};

pub fn state(object: qt.QObject) !*Preset {
    if (!object.inherits(class_name)) return error.ExpectedPreset;
    return PresetObject.from(object);
}

/// Registry getters expose independent wrappers around an immutable snapshot.
pub fn copy(parent: ?qt.QObject, source: qt.QObject) !qt.QObject {
    const original = try state(source);
    const object = try PresetObject.create(parent);
    errdefer object.delete();
    const self = PresetObject.from(object);
    self.value_identity = original.value_identity;
    for (original.properties, 0..) |value, index| self.replace(index, qt.QVariant.new3(value));
    self.bp2 = original.bp2;
    self.is_splint = original.is_splint;
    if (original.overrides) |value| self.overrides = qt.QVariant.new3(value);
    const diagnostic = qt.QVariant.new24("");
    defer diagnostic.delete();
    const profile = original.profile orelse return error.InvalidPresetProfile;
    const cloned = try profiles.cloneProfile(@ptrCast(profile.ptr), diagnostic) orelse return error.InvalidPresetProfile;
    self.profile = .{ .ptr = @ptrCast(cloned) };
    self.profile.?.setParent(object);
    try requireSuccess(diagnostic);
    return object;
}

pub const Preset = struct {
    pub const qt_class_name = class_name;
    object: qt.QObject,
    // Upstream copies retain an immutable shared-data identity. Selection
    // notifications compare that identity, while highlighting compares UUIDs.
    value_identity: ValueIdentity,
    properties: [8]qt.QVariant,
    profile: ?qt.QObject = null,
    overrides: ?qt.QVariant = null,
    bp2: bool = false,
    is_splint: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{
            .{ "id", "QString" },          .{ "templateId", "QString" },    .{ "name", "QString" },
            .{ "description", "QString" }, .{ "imageUrl", "QUrl" },         .{ "machineType", "QString" },
            .{ "data", "QVariantMap" },    .{ "overview", "QVariantList" },
        }, 0..) |field, index| {
            const property = builder.addProperty(field[0], field[1]);
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.setDesignable(true);
            property.setStored(true);
            property.setEnumOrFlag(index == 4 or index >= 6);
            property.delete();
        }
        inline for (.{
            .{ "qml_applyLegacySupportSettingsOverrides(QVariantMap)", "QVariantMap" },
            .{ "qml_applySupportSettingsOverrides(knobs::SupportSettingsProvider*)", "knobs::SupportSettingsProvider*" },
            .{ "qml_bp2Optimized()", "bool" },
            .{ "qml_getPrintSetting()", "PreForm::PrintSettings::QmlPrintSetting*" },
        }) |method| {
            const descriptor = builder.addMethod2(method[0], method[1]);
            descriptor.setConst();
            if (std.mem.startsWith(u8, method[0], "qml_apply"))
                descriptor.setParameterNames(allocator, &.{"supportSettings"});
            descriptor.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Preset {
        const self = try allocator.create(Preset);
        self.* = .{ .object = object, .value_identity = @enumFromInt(next_value_identity.fetchAdd(1, .monotonic)), .properties = undefined };
        for (&self.properties) |*value| value.* = qt.QVariant.new();
        return self;
    }

    pub fn deinit(self: *Preset) void {
        for (self.properties) |value| value.delete();
        if (self.overrides) |value| value.delete();
        allocator.destroy(self);
    }

    pub fn sharesValue(self: *const Preset, other: *const Preset) bool {
        return self.value_identity == other.value_identity;
    }

    pub fn dispatch(self: *Preset, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            assign(args, self.properties[@intCast(index)]);
            return;
        }
        if (call != Call.InvokeMetaMethod) return;
        switch (index) {
            0 => {
                const input = qml.variant(Type.QVariantMap, args[1].?);
                defer input.delete();
                const output = if (self.overrides) |resolved| try support.applyLegacy(resolved, input) else qt.QVariant.new3(input);
                defer output.delete();
                assign(args, output);
            },
            1 => {
                const source = qml.arg(?*anyopaque, args, 1).*;
                if (args[0]) |destination| @as(*?*anyopaque, @ptrCast(@alignCast(destination))).* = source;
                if (self.overrides) |resolved| {
                    const diagnostic = qt.QVariant.new24("");
                    defer diagnostic.delete();
                    const value = try profiles.applySupport(source, resolved, self.bp2, diagnostic);
                    try requireSuccess(diagnostic);
                    returnObject(args, value);
                }
            },
            2 => if (args[0] != null) {
                qml.arg(bool, args, 0).* = self.bp2;
            },
            3 => {
                const diagnostic = qt.QVariant.new24("");
                defer diagnostic.delete();
                const value = try profiles.cloneProfile(@ptrCast(self.profile.?.ptr), diagnostic);
                try requireSuccess(diagnostic);
                returnObject(args, value);
            },
            else => unreachable,
        }
    }

    fn replace(self: *Preset, index: usize, value: qt.QVariant) void {
        self.properties[index].delete();
        self.properties[index] = value;
    }
};

/// Construct an inline preset. File references must first be resolved by the registry.
pub fn create(parent: ?qt.QObject, data: qt.QVariant, profile: ?*anyopaque, diagnostic: qt.QVariant) !qt.QObject {
    try validate(data, "ScenePresets", diagnostic);
    var root = try Map.init(data);
    defer root.deinit();
    return construct(parent, data, profile, root.get("GlobalSettings") orelse return error.MissingPresetField, root.get("ModelSettings") orelse return error.MissingPresetField, diagnostic);
}

/// Retain the original document, including file references and extension fields,
/// while snapshotting its resolved settings. The registry owns reference loading
/// and profile selection; this boundary validates the document and resolved settings.
pub fn createResolved(parent: ?qt.QObject, data: qt.QVariant, profile: ?*anyopaque, global_data: qt.QVariant, model_data: qt.QVariant, diagnostic: qt.QVariant) !qt.QObject {
    try validate(data, "ScenePresets", diagnostic);
    return construct(parent, data, profile, global_data, model_data, diagnostic);
}

pub fn createDocument(parent: ?qt.QObject, document: documents.Document, diagnostic: qt.QVariant) !qt.QObject {
    try validate(document.data, "ScenePresets", diagnostic);
    const profile = try resolution.resolve(document.global, diagnostic);
    defer profile.delete();
    return construct(parent, document.data, @ptrCast(profile.ptr), document.global, document.model, diagnostic);
}

fn validate(data: qt.QVariant, schema: []const u8, diagnostic: qt.QVariant) !void {
    const validation = try json.validate(try native_context.library(), data, schema);
    defer validation.delete();
    diagnostic.swap(validation);
    try requireSuccess(diagnostic);
}

fn construct(parent: ?qt.QObject, data: qt.QVariant, profile: ?*anyopaque, global_data: qt.QVariant, model_data: qt.QVariant, diagnostic: qt.QVariant) !qt.QObject {
    try validate(global_data, "GlobalSettings", diagnostic);
    try validate(model_data, "ModelSettings", diagnostic);
    var root = try Map.init(data);
    defer root.deinit();
    var global = try Map.init(global_data);
    defer global.deinit();
    var model = try Map.init(model_data);
    defer model.deinit();
    const object = try PresetObject.create(parent);
    errdefer object.delete();
    const self = PresetObject.from(object);
    self.replace(0, try identifier(&root, "id", true));
    self.replace(1, try identifier(&root, "templateId", false));
    self.replace(2, try root.string("name", true));
    self.replace(3, try root.string("description", false));
    const image = try root.string("imageUrl", false);
    defer image.delete();
    const image_text = image.toString(allocator);
    defer allocator.free(image_text);
    const url = qt.QUrl.new3(image_text);
    defer url.delete();
    self.replace(4, qt.QVariant.new26(url));
    const cloned = try profiles.cloneProfile(profile, diagnostic) orelse return error.InvalidPresetProfile;
    self.profile = .{ .ptr = @ptrCast(cloned) };
    self.profile.?.setParent(object);
    self.replace(5, try profiles.machineId(cloned, diagnostic));
    try requireSuccess(diagnostic);
    self.replace(6, qt.QVariant.new3(data));
    if (global.get("bp2_optimized")) |value| self.bp2 = value.toBool();
    if (model.get("support_settings")) |input| {
        self.overrides = try profiles.resolveSupport(cloned, input, diagnostic);
        try requireSuccess(diagnostic);
    }
    self.replace(7, try overview(self.profile.?, &global, &model));
    return object;
}

fn identifier(root: *const Map, key: []const u8, nonnull: bool) !qt.QVariant {
    const value = try root.string(key, true);
    defer value.delete();
    const text = value.toString(allocator);
    defer allocator.free(text);
    const uuid = qt.QUuid.new6(text);
    defer uuid.delete();
    if (nonnull and uuid.isNull()) return error.InvalidPresetId;
    const canonical = uuid.toString(allocator);
    defer allocator.free(canonical);
    return qt.QVariant.new24(canonical);
}

fn translated(text: [:0]const u8) qt.QVariant {
    const value = qt.QCoreApplication.translate(allocator, "PreForm::Presets::QmlPreset", text);
    defer allocator.free(value);
    return qt.QVariant.new24(value);
}

fn row(title: [:0]const u8, value: qt.QVariant) !qt.QVariant {
    var fields: std.array_hash_map.String(qt.QVariant) = .empty;
    defer fields.deinit(allocator);
    const label = translated(title);
    defer label.delete();
    try fields.put(allocator, "title", label);
    try fields.put(allocator, "value", value);
    return qt.QVariant.new22(allocator, fields);
}

fn orientation(model: *const Map) !qt.QVariant {
    const value = model.get("orientation") orelse return translated("None");
    if (value.typeId() != Type.QVariantMap) return translated("None");
    var arch = try Map.init(value);
    defer arch.deinit();
    const normalize = arch.get("normalize") orelse return translated("None");
    if (!normalize.toBool()) return translated("None");
    // The native preset stores this vector in QVector3D's float components.
    var tilt: f32 = 0;
    if (arch.get("tilt_user_deg")) |angles| {
        const list = angles.toList(allocator);
        defer allocator.free(list);
        defer for (list) |item| item.delete();
        if (list.len != 3) return error.InvalidPresetOrientation;
        tilt = @floatCast(list[2].toDouble());
    }
    return translated(if (tilt == -90 or tilt == 90) "Vertical" else if (tilt == 0) "Flat" else "Tilted");
}

fn overview(profile: qt.QObject, global: *const Map, model: *const Map) !qt.QVariant {
    const resin = profile.property("materialNameWithVersion");
    defer resin.delete();
    const adaptive = profile.property("isAdaptiveThickness");
    defer adaptive.delete();
    const thickness = if (adaptive.toBool()) translated("Adaptive") else thickness: {
        const value = profile.property("layerThicknessAsDouble");
        defer value.delete();
        const locale = qt.QLocale.new();
        defer locale.delete();
        const number = locale.toString32(allocator, value.toDouble(), 'f', 3);
        defer allocator.free(number);
        const units = translated("mm");
        defer units.delete();
        const unit_text = units.toString(allocator);
        defer allocator.free(unit_text);
        const text = try std.fmt.allocPrint(allocator, "{s}\u{a0}{s}", .{ number, unit_text });
        defer allocator.free(text);
        break :thickness qt.QVariant.new24(text);
    };
    defer thickness.delete();
    const setting = profile.property("name");
    defer setting.delete();
    const direction = try orientation(model);
    defer direction.delete();
    const printer = try global.string("machine_type", true);
    defer printer.delete();
    var rows: [5]qt.QVariant = undefined;
    var count: usize = 0;
    defer for (rows[0..count]) |value| value.delete();
    inline for (.{ .{ "Resin:", resin }, .{ "Thickness:", thickness }, .{ "Print Settings:", setting }, .{ "Orientation:", direction }, .{ "Printer Type:", printer } }, 0..) |entry, index| {
        rows[index] = try row(entry[0], entry[1]);
        count += 1;
    }
    return qt.QVariant.new20(&rows);
}

pub const CreationResult = struct {
    pub const qt_class_name = "PreForm::Presets::QmlPresetCreationResult";
    object: qt.QObject,
    value: ?qt.QObject = null,
    success: bool = false,
    message: qt.QVariant,
    connection: ?qt.QMetaObject__Connection = null,

    pub fn create() !*CreationResult {
        return ResultObject.from(try ResultObject.create(null));
    }

    pub fn succeed(self: *CreationResult, value: qt.QObject) void {
        self.value = value;
        self.success = true;
        self.connection = qt.QObject.connect5(value, "2destroyed(QObject*)", self.object, "1valueDestroyed()", qt.qnamespace_enums.ConnectionType.UniqueConnection);
    }

    pub fn fail(self: *CreationResult, err: anyerror) void {
        const text = self.message.toString(allocator);
        defer allocator.free(text);
        if (text.len == 0) {
            const fallback = qt.QVariant.new24(@errorName(err));
            defer fallback.delete();
            self.message.swap(fallback);
        }
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ .{ "succeeded()", "bool" }, .{ "value()", pointer_name }, .{ "error()", "QString" } }, 0..) |method, index| {
            const descriptor = builder.addMethod2(method[0], method[1]);
            if (index == 0) descriptor.setConst();
            descriptor.delete();
        }
        const slot = builder.addSlot("valueDestroyed()");
        slot.setAccess(0);
        slot.delete();
    }

    pub fn init(object: qt.QObject) !*CreationResult {
        const self = try allocator.create(CreationResult);
        self.* = .{ .object = object, .message = qt.QVariant.new24("") };
        return self;
    }

    pub fn deinit(self: *CreationResult) void {
        if (self.connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        self.message.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *CreationResult, call: i32, index: i32, args: qml.Args) !void {
        if (call != Call.InvokeMetaMethod) return;
        switch (index) {
            0 => if (args[0] != null) {
                qml.arg(bool, args, 0).* = self.success;
            },
            1 => {
                if (args[0] != null) {
                    if (self.value) |value| value.setParent(qt.QObject{ .ptr = null });
                    qml.arg(?*anyopaque, args, 0).* = if (self.value) |value| @ptrCast(value.ptr) else null;
                }
            },
            2 => assign(args, self.message),
            3 => self.value = null,
            else => unreachable,
        }
    }
};

pub const Factory = struct {
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const method = builder.addMethod2("make(QVariantMap,QObject*)", "QObject*");
        method.delete();
        const resolved = builder.addMethod2("makeResolved(QVariantMap,QObject*,QVariantMap,QVariantMap)", "QObject*");
        resolved.delete();
        const file = builder.addMethod2("makeFromFile(QString,QObject*)", "QObject*");
        file.delete();
        inline for (.{ "resolve(QVariantMap)", "resolveFromFile(QString)" }) |signature| {
            const resolved_file = builder.addMethod2(signature, "QObject*");
            resolved_file.delete();
        }
    }

    pub fn init(_: qt.QObject) !*Factory {
        return allocator.create(Factory);
    }

    pub fn deinit(self: *Factory) void {
        allocator.destroy(self);
    }

    pub fn dispatch(_: *Factory, call: i32, index: i32, args: qml.Args) !void {
        if (call != Call.InvokeMetaMethod) return;
        const result = try CreationResult.create();
        errdefer result.object.delete();
        const value = make(result.object, index, args, result.message) catch |err| failure: {
            result.fail(err);
            break :failure null;
        };
        if (value) |preset| result.succeed(preset);
        returnObject(args, @ptrCast(result.object.ptr));
    }

    fn make(parent: qt.QObject, index: i32, args: qml.Args, diagnostic: qt.QVariant) !qt.QObject {
        if (index == 3) {
            const data = qml.variant(Type.QVariantMap, args[1].?);
            defer data.delete();
            const document = try documents.resolve(data, "", diagnostic);
            defer document.deinit();
            return createDocument(parent, document, diagnostic);
        }
        if (index == 4) {
            const path_value = qml.variant(Type.QString, args[1].?);
            defer path_value.delete();
            const path = path_value.toString(allocator);
            defer allocator.free(path);
            const document = try documents.load(path, diagnostic);
            defer document.deinit();
            return createDocument(parent, document, diagnostic);
        }
        const profile = qml.arg(?*anyopaque, args, 2).*;
        if (index == 2) {
            const path_value = qml.variant(Type.QString, args[1].?);
            defer path_value.delete();
            const path = path_value.toString(allocator);
            defer allocator.free(path);
            const document = try documents.load(path, diagnostic);
            defer document.deinit();
            return createResolved(parent, document.data, profile, document.global, document.model, diagnostic);
        }
        const data = qml.variant(Type.QVariantMap, args[1].?);
        defer data.delete();
        if (index == 0) return create(parent, data, profile, diagnostic);
        std.debug.assert(index == 1);
        const global = qml.variant(Type.QVariantMap, args[3].?);
        defer global.delete();
        const model = qml.variant(Type.QVariantMap, args[4].?);
        defer model.delete();
        return createResolved(parent, data, profile, global, model, diagnostic);
    }
};

fn assign(args: qml.Args, value: qt.QVariant) void {
    if (args[0]) |destination| {
        const type_id = value.typeId();
        qt.QMetaType.destruct(type_id, destination);
        _ = qt.QMetaType.construct(type_id, destination, value.constData());
    }
}

fn requireSuccess(diagnostic: qt.QVariant) !void {
    const message = diagnostic.toString(allocator);
    defer allocator.free(message);
    if (message.len != 0) return error.PresetCreationFailed;
}

fn returnObject(args: qml.Args, object: ?*anyopaque) void {
    if (args[0] != null) {
        qml.arg(?*anyopaque, args, 0).* = object;
    } else if (object) |value| {
        (qt.QObject{ .ptr = @ptrCast(value) }).delete();
    }
}
