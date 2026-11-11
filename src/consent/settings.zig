//! Persist the desktop's independent, versioned consent records with Qt.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const policy = @import("state.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Settings);
const Call = qt.qobjectdefs_enums.Call;
const MetaType = qt.qmetatype_enums.Type;
const groups = .{ .{ "analytics", "Analytics" }, .{ "diagnostics", "Diagnostics" }, .{ "models", "Models" } };
const Property = enum(i32) {
    allowedToCollectAnalyticsAndDiagnosticData,
    allowedToCollectModelData,
    answered,
    modelCollectionForced,
    modelCollectionDefault,
    analyticsAndDiagnosticCollectionForced,
    analyticsAndDiagnosticCollectionDefault,
    userAnswerNeeded,
    currentVersion,
    operatingSystem,
};
const Method = enum(i32) {
    answerChanged,
    consentFinalized,
    dataCollectionAllowed,
    dataCollectionDefault,
    dataCollectionCheckBoxEnabled,
    dataCollectionPreviouslyAllowed,
    modelLoggingAllowed,
    modelLoggingDefault,
    modelLoggingCheckBoxEnabled,
    shouldShowOptOutDialog,
    gotUserAnswer,
    setUserAnswer,
    updateUserAnswer,
    observeUiPreferences,
};

pub fn deviceDataAllowed() bool {
    return recordedConsent(&.{ 0, 1 });
}

pub fn modelDataAllowed() bool {
    return recordedConsent(&.{2});
}

fn recordedConsent(comptime indices: []const usize) bool {
    const settings = qt.QSettings.new14(qt.QObject{ .ptr = null });
    defer settings.delete();
    inline for (indices) |index| {
        const value = settings.value2("DataCollectionConsent/" ++ groups[index][1] ++ "/currentConsentStatus");
        defer value.delete();
        const text = value.toString(allocator);
        defer allocator.free(text);
        if (!std.mem.eql(u8, text, "accepted")) return false;
    }
    return true;
}

pub const Settings = struct {
    object: qt.QObject,
    settings: qt.QSettings,
    state: policy.State,
    version: []const u8,

    pub fn register() !void {
        try Object.register("DataCollectionConsent.Native", "ConsentSettings");
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "answerChanged()", "consentFinalized()" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{
            "dataCollectionAllowed()",           "dataCollectionDefault()",  "dataCollectionCheckBoxEnabled()",
            "dataCollectionPreviouslyAllowed()", "modelLoggingAllowed()",    "modelLoggingDefault()",
            "modelLoggingCheckBoxEnabled()",     "shouldShowOptOutDialog()", "gotUserAnswer()",
        }) |signature| {
            const method = builder.addMethod2(signature, "bool");
            method.delete();
        }
        inline for (.{ "setUserAnswer(bool,bool)", "updateUserAnswer(bool,bool,bool)" }) |signature| {
            const method = builder.addSlot(signature);
            method.delete();
        }
        // The adapter supplies the desktop receiver explicitly. Qt owns the
        // connection; consent policy keeps no UI owner or service-locator global.
        const observer = builder.addMethod2("observeUiPreferences(QObject*)", "void");
        observer.delete();
        inline for (std.meta.fieldNames(Property), 0..) |name, index| {
            const property = builder.addProperty32(name, if (index < 8) "bool" else "QString", @intFromEnum(Method.answerChanged));
            property.setReadable(true);
            property.setWritable(index == @intFromEnum(Property.currentVersion));
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*Settings {
        const self = try allocator.create(Settings);
        errdefer allocator.destroy(self);
        const version = try allocator.dupe(u8, "");
        errdefer allocator.free(version);
        self.* = .{ .object = object, .settings = qt.QSettings.new14(object), .state = .{}, .version = version };
        self.settings.beginGroup("DataCollectionConsent");
        inline for (groups) |entry| {
            self.settings.beginGroup(entry[1]);
            const status = self.readStatus("currentConsentStatus");
            const previous = self.readStatus("previousConsentStatus");
            @field(self.state, entry[0]) = .{
                .status = status,
                .previous = previous,
                .version = self.readText("preFormVersionOfStatusChange"),
            };
            self.settings.endGroup();
        }
        return self;
    }

    pub fn deinit(self: *Settings) void {
        inline for (groups) |entry| allocator.free(@field(self.state, entry[0]).version);
        allocator.free(self.version);
        self.settings.delete();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *Settings, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty) {
            switch (@as(Property, @enumFromInt(index))) {
                .allowedToCollectAnalyticsAndDiagnosticData => qml.arg(bool, args, 0).* = self.state.dataCollectionAllowed(),
                .allowedToCollectModelData => qml.arg(bool, args, 0).* = self.state.modelLoggingAllowed(),
                .answered => qml.arg(bool, args, 0).* = self.state.answered(),
                .modelCollectionForced, .analyticsAndDiagnosticCollectionForced => qml.arg(bool, args, 0).* = policy.collection_forced,
                .modelCollectionDefault => qml.arg(bool, args, 0).* = policy.models_default,
                .analyticsAndDiagnosticCollectionDefault => qml.arg(bool, args, 0).* = policy.analytics_default,
                .userAnswerNeeded => qml.arg(bool, args, 0).* = self.state.userAnswerNeeded(self.version),
                .currentVersion => writeText(args[0].?, self.version),
                .operatingSystem => {
                    const text = qt.QSysInfo.prettyProductName(allocator);
                    defer allocator.free(text);
                    writeText(args[0].?, text);
                },
            }
        } else if (call == Call.WriteProperty and index == @intFromEnum(Property.currentVersion)) {
            const value = qml.variant(MetaType.QString, args[0].?);
            defer value.delete();
            const text = value.toString(allocator);
            if (std.mem.eql(u8, self.version, text)) {
                allocator.free(text);
                return;
            }
            allocator.free(self.version);
            self.version = text;
            self.notify();
        } else if (call == Call.InvokeMetaMethod) {
            switch (@as(Method, @enumFromInt(index))) {
                .answerChanged, .consentFinalized => {},
                .dataCollectionAllowed, .dataCollectionPreviouslyAllowed => qml.arg(bool, args, 0).* = self.state.dataCollectionAllowed(),
                .dataCollectionDefault => qml.arg(bool, args, 0).* = policy.analytics_default,
                .dataCollectionCheckBoxEnabled, .modelLoggingCheckBoxEnabled => qml.arg(bool, args, 0).* = !policy.collection_forced,
                .modelLoggingAllowed => qml.arg(bool, args, 0).* = self.state.modelLoggingAllowed(),
                .modelLoggingDefault => qml.arg(bool, args, 0).* = policy.models_default,
                .shouldShowOptOutDialog => qml.arg(bool, args, 0).* = self.state.userAnswerNeeded(self.version),
                .gotUserAnswer => qml.arg(bool, args, 0).* = self.state.answered(),
                .setUserAnswer => try self.update(qml.arg(bool, args, 1).*, qml.arg(bool, args, 1).*, qml.arg(bool, args, 2).*),
                .updateUserAnswer => try self.update(qml.arg(bool, args, 1).*, qml.arg(bool, args, 2).*, qml.arg(bool, args, 3).*),
                .observeUiPreferences => {
                    const pointer = qml.arg(?*anyopaque, args, 1).* orelse return error.MissingConsentPreferenceObserver;
                    const observer = qt.QObject{ .ptr = @ptrCast(pointer) };
                    if (observer.metaObject().indexOfSlot("_refreshOrdering()") < 0) return error.ExpectedConsentPreferenceObserver;
                    const connection = qt.QObject.connect5(self.object, "2answerChanged()", observer, "1_refreshOrdering()", qt.qnamespace_enums.ConnectionType.UniqueConnection);
                    connection.delete();
                },
            }
        }
    }

    fn update(self: *Settings, analytics: bool, diagnostics: bool, models: bool) !void {
        if (self.version.len == 0) return error.MissingConsentVersion;
        var next = self.state;
        if (!next.updateUserAnswer(analytics, diagnostics, models, self.version)) return;
        const copies = blk: {
            var result: [groups.len][]const u8 = undefined;
            var copied: usize = 0;
            errdefer for (result[0..copied]) |text| allocator.free(text);
            for (&result) |*text| {
                text.* = try allocator.dupe(u8, self.version);
                copied += 1;
            }
            break :blk result;
        };
        inline for (groups, 0..) |entry, index| {
            allocator.free(@field(self.state, entry[0]).version);
            @field(next, entry[0]).version = copies[index];
        }
        self.state = next;
        inline for (groups) |entry| {
            const record = @field(self.state, entry[0]);
            self.settings.beginGroup(entry[1]);
            self.write("currentConsentStatus", @tagName(record.status));
            self.write("previousConsentStatus", @tagName(record.previous));
            self.write("preFormVersionOfStatusChange", record.version);
            self.settings.endGroup();
        }
        self.settings.sync();
        if (self.settings.status() != qt.qsettings_enums.Status.NoError) return error.ConsentSettingsWriteFailed;
        self.notify();
    }

    fn notify(self: *Settings) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(Method.answerChanged), &args);
    }

    fn readText(self: *Settings, key: []const u8) []const u8 {
        const value = self.settings.value2(key);
        defer value.delete();
        return value.toString(allocator);
    }

    fn readStatus(self: *Settings, key: []const u8) policy.Status {
        const text = self.readText(key);
        defer allocator.free(text);
        return std.meta.stringToEnum(policy.Status, text) orelse .unknown;
    }

    fn write(self: *Settings, key: []const u8, text: []const u8) void {
        const value = qt.QVariant.new24(text);
        defer value.delete();
        self.settings.setValue(key, value);
    }
};

fn writeText(destination: *anyopaque, text: []const u8) void {
    const value = qt.QVariant.new24(text);
    defer value.delete();
    qt.QMetaType.destruct(MetaType.QString, destination);
    _ = qt.QMetaType.construct(MetaType.QString, destination, value.constData());
}
