//! Original history gadget values, statuses and locale-dependent presentation.
const std = @import("std");
const qt = @import("libqt6zig");
const native_context = @import("../native/context.zig");
const allocator = std.heap.c_allocator;
pub const class_name = "PreForm::UI::PrintHistory::PrintData";
pub const status_name = "PreForm::UI::PrintHistory::PrintStatus";
pub const Status = enum(i32) { Aborted, Failed, NoVote, ThumbsUp, ThumbsDown };
pub const Field = enum {
    guid,
    jobName,
    materialName,
    layerThickness_mm,
    printSettingsName,
    layerCount,
    totalPrintTime_ms,
    section,
    printStartedAt,
    printFinishedAt,
    printerSerial,
    userName,
    userId,
    thumbnailUrl,
    printStatus,
    feedbackUrl,
};
extern fn preform_history_data_types(*const anyopaque) callconv(.c) c_int;
extern fn preform_history_data_value(*const anyopaque, qt.QVariant) callconv(.c) c_int;
pub extern fn preform_history_user_id(qt.QVariant) callconv(.c) c_int;
extern fn preform_history_default_name(usize, *anyopaque) callconv(.c) c_int;

pub fn register() !void {
    const builder = qt.QMetaObjectBuilder.new();
    defer builder.delete();
    builder.setClassName("PreForm::UI::PrintHistory::PrintDataState");
    builder.setSuperClass(qt.QMetaObject{ .ptr = null });
    builder.setFlags(4); // MOC's PropertyAccessInStaticMetaCall for a Q_GADGET.
    const enumeration = builder.addEnumerator("PrintStatus");
    enumeration.setIsScoped(true);
    inline for (std.enums.values(Status)) |value| _ = enumeration.addKey(@tagName(value), @intFromEnum(value));
    enumeration.delete();
    // Qt registrations and the enum's C++ ADL hook retain this metadata.
    const meta = builder.toMetaObject();
    if (preform_history_data_types(@ptrCast(meta.ptr)) != 1) return error.HistoryGadgetRegistrationFailed;
    if (qt.qqml_h.qmlRegisterUncreatableMetaObject(meta, "UI", 1, 0, "PrintData", "Print values are supplied by PrintHistory") < 0) return error.HistoryStatusRegistrationFailed;
}

pub const Row = struct {
    values: [std.enums.values(Field).len]qt.QVariant,
    gadget: qt.QVariant,

    pub fn parse(object: qt.QJsonObject) !Row {
        var self: Row = undefined;
        inline for (std.enums.values(Field)) |field| self.values[@intFromEnum(field)] = switch (field) {
            .layerThickness_mm => qt.QVariant.new9(0),
            .layerCount, .totalPrintTime_ms, .userId => qt.QVariant.new4(0),
            .printStatus => qt.QVariant.new4(@intFromEnum(Status.NoVote)),
            .thumbnailUrl => url(""),
            .feedbackUrl => qt.QVariant.new(),
            else => qt.QVariant.new24(""),
        };
        self.gadget = qt.QVariant.new();
        errdefer self.deinit();
        self.set(.guid, string(object, "guid"));
        self.set(.jobName, string(object, "name"));
        self.set(.materialName, string(object, "material_name"));
        const thickness = object.value("layer_thickness_mm");
        defer thickness.delete();
        self.set(.layerThickness_mm, qt.QVariant.new9(thickness.toDouble()));
        self.set(.printSettingsName, string(object, "print_settings_name"));
        if (empty(self.get(.printSettingsName))) {
            const name = qt.QVariant.new24("");
            if (preform_history_default_name((try native_context.library()).base, name.data().?) != 1) {
                name.delete();
                return error.HistoryDefaultSettingNameUnavailable;
            }
            self.set(.printSettingsName, name);
        }
        inline for (.{ .{ Field.layerCount, "layer_count" }, .{ Field.totalPrintTime_ms, "elapsed_duration_ms" } }) |spec| {
            const value = object.value(spec[1]);
            defer value.delete();
            self.set(spec[0], qt.QVariant.new4(value.toInt()));
        }
        self.set(.printerSerial, string(object, "printer"));
        const user_value = object.value("user");
        defer user_value.delete();
        if (!user_value.isNull() and !user_value.isUndefined()) {
            const user = user_value.toObject();
            defer user.delete();
            const first = string(user, "first_name");
            defer first.delete();
            const last = string(user, "last_name");
            defer last.delete();
            const a = first.toString(allocator);
            defer allocator.free(a);
            const b = last.toString(allocator);
            defer allocator.free(b);
            const joined = try std.fmt.allocPrint(allocator, "{s} {s}", .{ a, b });
            defer allocator.free(joined);
            self.set(.userName, qt.QVariant.new24(joined));
            const id = user.value("id");
            defer id.delete();
            self.set(.userId, qt.QVariant.new4(id.toInt()));
        }
        self.set(.printStatus, qt.QVariant.new4(@intFromEnum(status(object))));
        self.set(.thumbnailUrl, thumbnail(object));
        const started = string(object, "print_started_at");
        defer started.delete();
        const finished = string(object, "print_finished_at");
        defer finished.delete();
        self.set(.section, formatDate(started, true));
        self.set(.printStartedAt, formatDate(started, false));
        self.set(.printFinishedAt, formatDate(finished, false));
        try self.rebuild();
        return self;
    }
    pub fn get(self: *const Row, field: Field) qt.QVariant {
        return self.values[@intFromEnum(field)];
    }
    pub fn set(self: *Row, field: Field, value: qt.QVariant) void {
        self.values[@intFromEnum(field)].delete();
        self.values[@intFromEnum(field)] = value;
    }
    pub fn state(self: *const Row) Status {
        return @enumFromInt(self.get(.printStatus).toInt());
    }
    pub fn rebuild(self: *Row) !void {
        var fields: std.array_hash_map.String(qt.QVariant) = .empty;
        defer fields.deinit(allocator);
        inline for (std.enums.values(Field)) |field| try fields.put(allocator, @tagName(field), self.get(field));
        const input = qt.QVariant.new22(allocator, fields);
        defer input.delete();
        const value = qt.QVariant.new();
        errdefer value.delete();
        if (preform_history_data_value(input.constData().?, value) != 1) return error.HistoryGadgetConstructionFailed;
        self.gadget.delete();
        self.gadget = value;
    }
    pub fn deinit(self: *Row) void {
        for (self.values) |value| value.delete();
        self.gadget.delete();
    }
};

pub fn string(object: qt.QJsonObject, key: []const u8) qt.QVariant {
    const value = object.value(key);
    defer value.delete();
    const text = value.toString(allocator);
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}
pub fn status(object: qt.QJsonObject) Status {
    const state_value = string(object, "status");
    defer state_value.delete();
    const state_text = state_value.toString(allocator);
    defer allocator.free(state_text);
    if (std.mem.eql(u8, state_text, "ABORTED")) return .Aborted;
    if (std.mem.eql(u8, state_text, "ERROR")) return .Failed;
    const success = object.value("print_run_success");
    defer success.delete();
    if (success.isNull() or success.isUndefined()) return .NoVote;
    const nested = success.toObject();
    defer nested.delete();
    const vote = string(nested, "print_run_success");
    defer vote.delete();
    const text = vote.toString(allocator);
    defer allocator.free(text);
    return if (std.mem.eql(u8, text, "SUCCESS")) .ThumbsUp else .ThumbsDown;
}
pub fn thumbnail(object: qt.QJsonObject) qt.QVariant {
    const value = object.value("print_thumbnail");
    defer value.delete();
    const nested = value.toObject();
    defer nested.delete();
    const text_value = string(nested, "thumbnail");
    defer text_value.delete();
    const text = text_value.toString(allocator);
    defer allocator.free(text);
    return url(text);
}
pub fn url(text: []const u8) qt.QVariant {
    const value = qt.QUrl.new3(text);
    defer value.delete();
    return qt.QVariant.new26(value);
}
pub fn equal(a: qt.QVariant, b: qt.QVariant) bool {
    if (a.typeId() != b.typeId()) return false;
    const meta = a.metaType();
    defer meta.delete();
    return meta.equals(a.constData(), b.constData());
}
fn empty(value: qt.QVariant) bool {
    const text = value.toString(allocator);
    defer allocator.free(text);
    return text.len == 0;
}
fn formatDate(value: qt.QVariant, section: bool) qt.QVariant {
    const text = value.toString(allocator);
    defer allocator.free(text);
    const parsed = qt.QDateTime.fromString22(text, qt.qnamespace_enums.DateFormat.ISODate);
    defer parsed.delete();
    const local = parsed.toLocalTime();
    defer local.delete();
    const locale = qt.QLocale.new();
    defer locale.delete();
    const result = if (section) locale.toString13(allocator, local, "dddd") else locale.toString28(allocator, local, qt.qlocale_enums.FormatType.ShortFormat);
    defer allocator.free(result);
    return qt.QVariant.new24(result);
}
