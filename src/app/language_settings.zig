//! Desktop language selection; upstream translations take effect on restart.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(LanguageSettings);
const Method = enum(i32) { qml_getDefaultLanguageCode, qml_setUserPreferredLanguage, qml_getSupportedLanguages };
const preference_key = "userPreferredLanguage";
const Language = struct { code: []const u8, label: []const u8 };

// The desktop deduplicates its locale map (zh and zh-Hans are aliases), then
// sorts the selector by its language codes, using QString order.
// Pinned Mac map: 0x10010e04c; native labels: 0x100110a80.
const languages = [_]Language{
    .{ .code = "de", .label = "Deutsch" },
    .{ .code = "en", .label = "English" },
    .{ .code = "es", .label = "Español" },
    .{ .code = "fr", .label = "Français" },
    .{ .code = "it", .label = "Italiano" },
    .{ .code = "ja", .label = "日本語" },
    .{ .code = "zh", .label = "简体中文" },
    .{ .code = "zh-Hant", .label = "繁體中文" },
};

fn supportedCode(code: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, code, "zh-Hans")) return "zh";
    for (languages) |language| if (std.mem.eql(u8, code, language.code)) return language.code;
    return null;
}

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "PreFormLanguageSettings");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm", "PreFormLanguageSettings", @ptrCast(object.ptr), null) < 0)
        return error.LanguageSettingsRegistrationFailed;
    return object;
}

const LanguageSettings = struct {
    pub const qt_class_name = "PreForm::LibPreForm::PreFormLanguageSettings";
    settings: qt.QSettings,
    translator: qt.QTranslator,
    installed: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        builder.addMethod2("qml_getDefaultLanguageCode()", "QString").delete();
        const setter = builder.addMethod2("qml_setUserPreferredLanguage(QString)", "void");
        setter.setParameterNames(allocator, &.{"languageCode"});
        setter.delete();
        builder.addMethod2("qml_getSupportedLanguages()", "QVariantList").delete();
    }

    pub fn init(object: qt.QObject) !*LanguageSettings {
        const self = try allocator.create(LanguageSettings);
        self.* = .{ .settings = qt.QSettings.new14(object), .translator = qt.QTranslator.new() };
        return self;
    }

    pub fn ready(self: *LanguageSettings) !void {
        const code = self.defaultCode();
        if (std.mem.eql(u8, code, "en")) return;
        const locale = qt.QLocale.new2(code);
        defer locale.delete();
        // Catalogs are recovered verbatim from the Mac executable's resources.
        if (!self.translator.load5(locale, "PreForm", "_", ":/i18n", ""))
            return error.LanguageTranslationUnavailable;
        if (!qt.QCoreApplication.installTranslator(self.translator))
            return error.LanguageTranslationInstallationFailed;
        self.installed = true;
    }

    pub fn deinit(self: *LanguageSettings) void {
        if (self.installed) _ = qt.QCoreApplication.removeTranslator(self.translator);
        self.translator.delete();
        self.settings.sync();
        self.settings.delete();
        allocator.destroy(self);
    }

    fn defaultCode(self: *LanguageSettings) []const u8 {
        const fallback = qt.QVariant.new24("");
        defer fallback.delete();
        const value = self.settings.value(preference_key, fallback);
        defer value.delete();
        const stored = value.toString(allocator);
        defer allocator.free(stored);
        if (supportedCode(stored)) |code| return code;

        const system = qt.QLocale.system();
        defer system.delete();
        const choices = system.uiLanguages(allocator);
        defer {
            for (choices) |choice| allocator.free(choice);
            allocator.free(choices);
        }
        for (choices) |choice| if (supportedCode(choice)) |code| return code;
        return "en";
    }

    fn supportedLanguages() !qt.QVariant {
        var values: [languages.len]qt.QVariant = undefined;
        var count: usize = 0;
        defer for (values[0..count]) |value| value.delete();
        for (languages, &values) |language, *value| {
            var fields: std.array_hash_map.String(qt.QVariant) = .empty;
            defer fields.deinit(allocator);
            const text = qt.QVariant.new24(language.label);
            const code = qt.QVariant.new24(language.code);
            const enabled = qt.QVariant.new24("true");
            defer text.delete();
            defer code.delete();
            defer enabled.delete();
            try fields.put(allocator, "text", text);
            try fields.put(allocator, "value", code);
            try fields.put(allocator, "enabled", enabled);
            value.* = qt.QVariant.new22(allocator, fields);
            count += 1;
        }
        return qt.QVariant.new20(&values);
    }

    pub fn dispatch(self: *LanguageSettings, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        switch (@as(Method, @enumFromInt(index))) {
            .qml_getDefaultLanguageCode => {
                const value = qt.QVariant.new24(self.defaultCode());
                defer value.delete();
                try qml.store(args[0], qt.qmetatype_enums.Type.QString, value);
            },
            .qml_setUserPreferredLanguage => {
                const argument = qml.variant(qt.qmetatype_enums.Type.QString, args[1].?);
                defer argument.delete();
                const code = argument.toString(allocator);
                defer allocator.free(code);
                if (supportedCode(code) == null) return;
                self.settings.setValue(preference_key, argument);
            },
            .qml_getSupportedLanguages => {
                const value = try supportedLanguages();
                defer value.delete();
                try qml.store(args[0], qt.qmetatype_enums.Type.QVariantList, value);
            },
        }
    }
};
