//! Preserve the server's supported formats, translations, and URL matching rules.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");
const qml = @import("../qt/object.zig");
const allocator = std.heap.c_allocator;
const Call = qt.qobjectdefs_enums.Call;
const Type = qt.qmetatype_enums.Type;

pub fn register() !void {
    try qml.Object(KnownFormats).register("FileFormats.Native", "KnownFormats");
    try qml.Object(Metadata(.form)).register("FileFormats.Native", "FormMetadata");
    try qml.Object(Metadata(.stl)).register("FileFormats.Native", "StlMetadata");
    try qml.Object(Metadata(.fps)).register("FileFormats.Native", "FpsMetadata");
}

const KnownFormats = struct {
    metadata: [3]qt.QObject,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "FORM", "MODEL_STL", "MATERIAL_FPS" }) |name| {
            const property = builder.addProperty(name, "QObject*");
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(true);
            property.delete();
        }
        inline for (.{
            .{ "qml_getModelFileFilters()", "QStringList" },
            .{ "qml_getSceneImportFileFilters()", "QStringList" },
            .{ "qml_isSupportedMaterialFile(QUrl)", "bool" },
            .{ "qml_getMaterialImportFileFilters()", "QStringList" },
            .{ "qml_getMaterialExportFileFilters()", "QStringList" },
            .{ "qml_isSupportedModelFile(QUrl)", "bool" },
            .{ "qml_isSupportedCadFile(QUrl)", "bool" },
            .{ "qml_getSceneImportFormatsExtensions()", "QStringList" },
            .{ "qml_getModelFileShortNames(bool)", "QStringList" },
            .{ "qml_getModelFileShortNames()", "QStringList" },
            .{ "qml_getSceneImportFormatsShortNames(bool)", "QStringList" },
            .{ "qml_getSceneImportFormatsShortNames()", "QStringList" },
        }) |entry| {
            const method = builder.addMethod2(entry[0], entry[1]);
            method.delete();
        }
    }

    pub fn init(object: qt.QObject) !*KnownFormats {
        const self = try allocator.create(KnownFormats);
        errdefer allocator.destroy(self);
        const form = try qml.Object(Metadata(.form)).create(object);
        errdefer form.delete();
        const stl = try qml.Object(Metadata(.stl)).create(object);
        errdefer stl.delete();
        const fps = try qml.Object(Metadata(.fps)).create(object);
        self.* = .{ .metadata = .{ form, stl, fps } };
        return self;
    }

    pub fn deinit(self: *KnownFormats) void {
        allocator.destroy(self);
    }

    pub fn dispatch(self: *KnownFormats, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            qml.arg(?*anyopaque, args, 0).* = @ptrCast(self.metadata[@intCast(index)].ptr);
            return;
        }
        if (call != Call.InvokeMetaMethod) return;
        const api = try native_context.library();
        switch (index) {
            2 => qml.arg(bool, args, 0).* = api.function(.supported_material_file)(args[1].?),
            5 => qml.arg(bool, args, 0).* = api.function(.supported_model_file)(args[1].?),
            6 => qml.arg(bool, args, 0).* = api.function(.supported_cad_file)(args[1].?),
            else => {
                const destination = args[0] orelse return;
                // These nontrivial C++ Qt returns use an explicit hidden result
                // pointer on the pinned x86-64 ABI. Replace Qt's existing value.
                qt.QMetaType.destruct(Type.QStringList, destination);
                switch (index) {
                    0 => api.function(.model_file_filters)(destination),
                    1 => api.function(.scene_file_filters)(destination),
                    3 => api.function(.material_import_filters)(destination),
                    4 => api.function(.material_export_filters)(destination),
                    7 => api.function(.scene_file_extensions)(destination),
                    8, 9 => api.function(.model_file_short_names)(destination, index == 9 or qml.arg(bool, args, 1).*),
                    10, 11 => api.function(.scene_file_short_names)(destination, index == 11 or qml.arg(bool, args, 1).*),
                    else => unreachable,
                }
            },
        }
    }
};

const Format = enum { form, stl, fps };

fn Metadata(comptime format: Format) type {
    return struct {
        const Self = @This();
        value: native.FileFormat,
        api: native.Library,

        pub fn describe(builder: qt.QMetaObjectBuilder) void {
            inline for (.{
                .{ "qml_userVisibleNameShort()", "QString" },
                .{ "qml_isSameFormat(QUrl)", "bool" },
                .{ "qml_fileFilter()", "QString" },
            }) |entry| {
                const method = builder.addMethod2(entry[0], entry[1]);
                method.delete();
            }
        }

        pub fn init(_: qt.QObject) !*Self {
            const api = try native_context.library();
            const self = try allocator.create(Self);
            self.api = api;
            api.function(switch (format) {
                .form => .form_file_metadata,
                .stl => .stl_file_metadata,
                .fps => .fps_file_metadata,
            })(&self.value);
            return self;
        }

        pub fn deinit(self: *Self) void {
            // Entry zero is the complete, non-deleting virtual destructor.
            const table: *const [*]const *const fn (*native.FileFormat) callconv(.c) void = @ptrCast(&self.value);
            table.*[0](&self.value);
            allocator.destroy(self);
        }

        pub fn dispatch(self: *Self, call: i32, index: i32, args: qml.Args) !void {
            if (call != Call.InvokeMetaMethod) return;
            if (index == 1) {
                qml.arg(bool, args, 0).* = self.api.function(.format_matches_url)(&self.value, args[1].?);
                return;
            }
            const destination = args[0] orelse return;
            qt.QMetaType.destruct(Type.QString, destination);
            switch (index) {
                0 => self.api.function(.format_short_name)(destination, &self.value),
                2 => self.api.function(if (format == .stl) .model_format_file_filter else .format_file_filter)(destination, &self.value),
                else => unreachable,
            }
        }
    };
}
