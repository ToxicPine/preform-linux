//! Typed print-settings step with native selections and controller-supplied policy.
const native_context = @import("../../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("../step.zig");
const cards = @import("../card.zig");
const selections = @import("../selection.zig");
const settings = @import("settings.zig");
const options = @import("options.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Step);
const Type = qt.qmetatype_enums.Type;
const context = "PreForm::UI::JobSetup::PrintSettingsStep";

/// Every policy input is explicit. Hardware/firmware capability detection and
/// the dashboard URL backend belong to the controller that configures the step.
pub const Config = struct {
    seamline_supported: bool,
    minimize_seamline: bool,
    job_label_supported: bool,
    job_label_enabled: bool,
    bp2_supported: bool,
    bp2_optimized: bool,
    timelapse_supported: bool,
    timelapse_enabled: bool,
    show_descriptions: bool,
    download_url: qt.QVariant,

    pub fn parse(value: qt.QVariant) !Config {
        var fields = value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |entry| entry.delete();
            fields.deinit(allocator);
        }
        if (fields.count() != @typeInfo(Config).@"struct".fields.len) return error.InvalidPrintSettingsConfiguration;
        const url = fields.get("download_url") orelse return error.InvalidPrintSettingsConfiguration;
        if (url.typeId() != Type.QString and url.typeId() != Type.QUrl) return error.InvalidPrintSettingsConfiguration;
        var result: Config = undefined;
        result.download_url = qt.QVariant.new3(url);
        errdefer result.deinit();
        if (!result.download_url.convert2(Type.QUrl)) return error.InvalidPrintSettingsConfiguration;
        inline for (@typeInfo(Config).@"struct".fields) |field| if (field.type == bool) {
            const input = fields.get(field.name) orelse return error.InvalidPrintSettingsConfiguration;
            if (input.typeId() != Type.Bool) return error.InvalidPrintSettingsConfiguration;
            @field(result, field.name) = input.toBool();
        };
        return result;
    }
    pub fn copy(self: Config) Config {
        var result = self;
        result.download_url = qt.QVariant.new3(self.download_url);
        return result;
    }
    pub fn deinit(self: Config) void {
        self.download_url.delete();
    }
};
const property_specs = .{
    .{ "printSettingSelectionModel", selections.Selection.qt_class_name ++ "*", 0, false },
    .{ "downloadPrintSettingsUrl", "QUrl", 3, false },
    .{ "seamlineSettingSupported", "bool", 5, true },
    .{ "seamlineSelectionModel", selections.Selection.qt_class_name ++ "*", 4, false },
    .{ "jobLabelSupported", "bool", 7, false },
    .{ "jobLabelEnabled", "bool", 8, true },
    .{ "fuseJobLabelCard", cards.Card.pointer_name, -1, false },
    .{ "bp2OptimizationSupported", "bool", 9, false },
    .{ "bp2Optimized", "bool", 10, true },
    .{ "formAutoSettingCard", cards.Card.pointer_name, -1, false },
    .{ "timelapseSupported", "bool", 11, false },
    .{ "timelapseEnabled", "bool", 12, true },
    .{ "timelapseSettingCard", cards.Card.pointer_name, -1, false },
};
const signals = .{ "printSettingSelectionModelChanged()", "printSettingSelectionChanged()", "requestDashboardView(QString)", "downloadPrintSettingsUrlChanged()", "seamlineSelectionModelChanged()", "seamlineSettingSupportedChanged()", "seamlineSelectionChanged()", "jobLabelSupportedChanged()", "jobLabelEnabledChanged()", "bp2OptimizationSupportedChanged()", "bp2OptimizedChanged()", "timelapseSupportedChanged()", "timelapseEnabledChanged()", "requestOpenPrintSettingsEditor()" };

pub fn register() !void {
    try Object.registerUncreatable("UI.JobSetup", "PrintSettingsStep");
}
pub fn from(object: qt.QObject) !*Step {
    if (!object.inherits("PrintSettingsStep")) return error.ExpectedPrintSettingsStep;
    return Object.from(object);
}
pub fn create(parent: qt.QObject, identifier: qt.QVariant, incoming: ?*anyopaque, config: Config, number: i32) !*Step {
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    try self.configure(identifier, incoming, config, number, false);
    return self;
}

pub const Step = struct {
    base: base.Step,
    profile_model: ?*selections.Selection = null,
    seamline_model: ?*selections.Selection = null,
    exposed: [2]bool = .{ false, false },
    addon_cards: [3]?*cards.Card = @splat(null),
    config: ?Config = null,
    identifier: ?qt.QVariant = null,
    material: ?[]const u8 = null,
    rebuilding: bool = false,
    model_connections: [4]?qt.QMetaObject__Connection = @splat(null),
    registry_connections: [2]?qt.QMetaObject__Connection = @splat(null),
    editor_connection: ?qt.QMetaObject__Connection = null,

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (signals) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "profileSelectionChanged()", "modelSeamlineChanged()", "modelCardClicked()", "registryChanged()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.delete();
        }
        inline for (property_specs) |spec| {
            const property = builder.addProperty32(spec[0], spec[1], spec[2]);
            property.setReadable(true);
            property.setWritable(spec[3]);
            property.setConstant(spec[2] < 0);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Step {
        const self = try allocator.create(Step);
        self.* = .{ .base = base.Step.initialize(object) };
        errdefer {
            self.base.release();
            allocator.destroy(self);
        }
        inline for (.{ .{ base.Field.short_title, "Print Settings" }, .{ base.Field.title, "Choose Print Settings" }, .{ base.Field.link_text, "Create or Import Custom Print Setting" }, .{ base.Field.link_tooltip, "Open the Print Settings Editor." } }) |entry|
            try translated(&self.base, entry[0], entry[1]);
        const half = qt.QVariant.new8(true);
        defer half.delete();
        try self.base.set(.half_width, half);
        const section = qt.QVariant.new4(@intFromEnum(base.Section.global_settings));
        defer section.delete();
        try self.base.set(.section, section);
        try self.base.text(.component, "qrc:/qt/qml/UI/JobSetup/JobSetupPrintSettingsStep.qml");
        inline for (.{ options.Kind.job_label, options.Kind.bp2, options.Kind.timelapse }, 0..) |kind, index|
            self.addon_cards[index] = try options.optionCard(object, kind);
        return self;
    }
    pub fn ready(self: *Step) !void {
        if (native_context.printSettingRegistry()) |source| {
            self.registry_connections = .{
                qt.QObject.connect(source, "2customPrintSettingsChanged()", self.base.object, "1registryChanged()"),
                qt.QObject.connect(source, "2materialBasedPrintSettingsChanged()", self.base.object, "1registryChanged()"),
            };
        } else |_| {}
        self.editor_connection = qt.QObject.connect(self.base.object, "2linkActionTriggered()", self.base.object, "2requestOpenPrintSettingsEditor()");
    }
    pub fn deinit(self: *Step) void {
        disconnect(&self.model_connections);
        disconnect(&self.registry_connections);
        if (self.editor_connection) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        }
        if (self.config) |config| config.deinit();
        if (self.identifier) |identifier| identifier.delete();
        if (self.material) |material| allocator.free(material);
        self.base.release();
        allocator.destroy(self);
    }
    pub fn jobLabelSupported(self: *Step) bool {
        const config = self.config orelse return false;
        const material = self.material orelse return false;
        const code = material[0..@min(material.len, 6)];
        return config.job_label_supported and !std.mem.eql(u8, code, "FLTP9G") and !std.mem.eql(u8, code, "FLPLPG");
    }
    fn download(self: *Step) qt.QVariant {
        if (self.material) |material| if (std.mem.eql(u8, material, "FLGPCO05"))
            return qt.QVariant.new3(self.config.?.download_url);
        const meta = qt.QMetaType.new4(Type.QUrl);
        defer meta.delete();
        return qt.QVariant.new2(meta);
    }
    pub fn updatedPrintSetting(self: *Step) !?*anyopaque {
        const model = self.profile_model orelse return null;
        const selected = model.selected orelse return null;
        if (selected != .profile) return error.ExpectedPrintSettingSelection;
        const config = self.config.?;
        return try options.apply(@ptrCast(selected.profile.ptr), try options.selected(self.seamline_model.?), if (config.timelapse_supported) config.timelapse_enabled else null, config.bp2_supported and config.bp2_optimized);
    }
    pub fn configure(self: *Step, identifier: qt.QVariant, incoming: ?*anyopaque, config: Config, number: i32, repair: bool) !void {
        if (number < 0) return error.InvalidJobSetupStepNumber;
        if (self.rebuilding) return error.JobSetupStepRefreshInProgress;
        self.rebuilding = true;
        defer self.rebuilding = false;
        var committed = false;
        const next_config = config.copy();
        errdefer if (!committed) next_config.deinit();
        const next_identifier = qt.QVariant.new3(identifier);
        errdefer if (!committed) next_identifier.delete();
        var fields = identifier.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |value| value.delete();
            fields.deinit(allocator);
        }
        const material_value = fields.get("versioned_material_code") orelse return error.InvalidMaterialIdentifier;
        const machine = fields.get("machine_type_id") orelse return error.InvalidMaterialIdentifier;
        // An incomplete working selection has no profiles yet. Keep its model
        // empty rather than inventing a thickness or resolving an invalid ID.
        const next = if (fields.contains("layer_thickness_mm"))
            try settings.create(self.base.object, identifier, if (repair) null else incoming, config.show_descriptions)
        else
            try selections.create(self.base.object);
        errdefer if (!committed) next.object.delete();
        const seam = try options.seamline(self.base.object, if (config.minimize_seamline) .minimize else .center);
        errdefer if (!committed) seam.object.delete();
        const before = if (self.profile_model) |model| model.selected else null;
        if (repair) if (before) |previous| {
            for (next.cards.items) |card| if (try card.choice.?.eql(previous)) {
                next.selected = card.choice;
                break;
            };
        };
        const same = if (before) |previous| if (next.selected) |value| try previous.eql(value) else false else next.selected == null;
        const material = material_value.toString(allocator);
        errdefer if (!committed) allocator.free(material);
        const metadata = try qml.invoke(try native_context.pluginManager(), "qml_getMachineTypeMetadataWithMachineTypeId(QString)", &.{machine});
        defer metadata.delete();
        const sls = try qml.gadgetProperty(metadata, "isSLSOrUnknown");
        defer sls.delete();
        const previous_config = self.config;
        const old_label_support = self.jobLabelSupported();
        const old_download = self.download();
        defer old_download.delete();
        const old_profile = self.profile_model;
        const old_seamline = self.seamline_model;
        const exposed = self.exposed;
        disconnect(&self.model_connections);
        if (self.identifier) |value| value.delete();
        if (self.material) |value| allocator.free(value);
        self.identifier = next_identifier;
        self.material = material;
        self.config = next_config;
        self.profile_model = next;
        self.seamline_model = seam;
        self.exposed = .{ false, false };
        committed = true;
        defer if (previous_config) |previous| previous.deinit();
        self.model_connections[0] = qt.QObject.connect(next.object, "2selectionChanged()", self.base.object, "1profileSelectionChanged()");
        self.model_connections[1] = qt.QObject.connect(next.object, "2cardClicked()", self.base.object, "1modelCardClicked()");
        self.model_connections[2] = qt.QObject.connect(seam.object, "2selectionChanged()", self.base.object, "1modelSeamlineChanged()");
        self.model_connections[3] = qt.QObject.connect(seam.object, "2cardClicked()", self.base.object, "1modelCardClicked()");
        const number_value = qt.QVariant.new4(number);
        defer number_value.delete();
        try self.base.set(.number, number_value);
        try translated(&self.base, .description, if (sls.toBool()) "For more information on choosing the right print setting, click ‘Learn More’ for support articles. Legacy print settings may be removed from PreForm in a future update, but will remain available for download on the support article." else "Print settings control print speed, support tip shape, and other aspects of print performance.");
        try self.base.text(.learn_more, if (sls.toBool()) "https://formlabs.com/r/choosing-print-settings-sls/" else "https://formlabs.com/r/choosing-print-settings-sla/");
        selections.retire(old_profile, exposed[0]);
        selections.retire(old_seamline, exposed[1]);
        try self.updateSummary();
        self.emit(0, null);
        self.emit(4, null);
        if (!same) self.emit(1, null);
        inline for (.{ .{ "seamline_supported", 5 }, .{ "minimize_seamline", 6 }, .{ "job_label_enabled", 8 }, .{ "bp2_supported", 9 }, .{ "bp2_optimized", 10 }, .{ "timelapse_supported", 11 }, .{ "timelapse_enabled", 12 } }) |entry| {
            if (previous_config == null or @field(previous_config.?, entry[0]) != @field(config, entry[0])) self.emit(entry[1], null);
        }
        if (old_label_support != self.jobLabelSupported()) self.emit(7, null);
        const url = self.download();
        defer url.delete();
        const url_meta = url.metaType();
        defer url_meta.delete();
        if (!url_meta.equals(url.constData(), old_download.constData())) self.emit(3, null);
    }
    fn emit(self: *Step, index: i32, forwarded: ?qml.Args) void {
        var empty = [_]?*anyopaque{null};
        if (forwarded) |args| Object.emit(self.base.object, index, args[0..if (index == 2) 2 else 1]) else Object.emit(self.base.object, index, &empty);
    }
    fn updateSummary(self: *Step) !void {
        const value = blk: {
            const model = self.profile_model orelse break :blk qt.QVariant.new24("");
            const selected_value = model.selected orelse break :blk qt.QVariant.new24("");
            if (selected_value != .profile) return error.ExpectedPrintSettingSelection;
            break :blk selected_value.profile.property("description");
        };
        defer value.delete();
        try self.base.setSummary(value);
    }
    pub fn dispatch(self: *Step, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const config = self.config;
            switch (index) {
                0, 3 => {
                    const model = if (index == 0) self.profile_model else self.seamline_model;
                    self.exposed[if (index == 0) @as(usize, 0) else 1] = true;
                    if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = if (model) |value| @ptrCast(value.object.ptr) else null;
                },
                1 => {
                    const value = self.download();
                    defer value.delete();
                    qt.QMetaType.destruct(Type.QUrl, args[0].?);
                    _ = qt.QMetaType.construct(Type.QUrl, args[0].?, value.constData());
                },
                6, 9, 12 => {
                    const i: usize = switch (index) {
                        6 => 0,
                        9 => 1,
                        else => 2,
                    };
                    qml.arg(?*anyopaque, args, 0).* = if (self.addon_cards[i]) |value| @ptrCast(value.object.ptr) else null;
                },
                2, 4, 5, 7, 8, 10, 11 => qml.arg(bool, args, 0).* = if (config) |value| switch (index) {
                    2 => value.seamline_supported,
                    4 => self.jobLabelSupported(),
                    5 => value.job_label_enabled,
                    7 => value.bp2_supported,
                    8 => value.bp2_optimized,
                    10 => value.timelapse_supported,
                    else => value.timelapse_enabled,
                } else false,
                else => {},
            }
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            if (self.config) |*config| {
                const input = qml.arg(bool, args, 0).*;
                switch (index) {
                    2 => if (config.seamline_supported != input) {
                        config.seamline_supported = input;
                        self.emit(5, null);
                    },
                    5 => if (config.job_label_enabled != input) {
                        config.job_label_enabled = input;
                        self.emit(8, null);
                    },
                    8 => if (config.bp2_optimized != input) {
                        config.bp2_optimized = input;
                        self.emit(10, null);
                    },
                    11 => if (config.timelapse_supported and config.timelapse_enabled != input) {
                        config.timelapse_enabled = input;
                        self.emit(12, null);
                    },
                    else => {},
                }
            }
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (index) {
            0...13 => self.emit(index, args),
            14 => {
                try self.updateSummary();
                self.emit(1, null);
            },
            15 => {
                self.config.?.minimize_seamline = (try options.selected(self.seamline_model.?)) == .minimize;
                self.emit(6, null);
            },
            16 => self.base.emit(3),
            17 => if (!self.rebuilding) {
                if (self.identifier) |identifier| try self.configure(identifier, null, self.config.?, self.base.number(), true);
            },
            else => {},
        };
    }
};
fn translated(step: *base.Step, field: base.Field, text: [:0]const u8) !void {
    const value = qt.QCoreApplication.translate(allocator, context, text);
    defer allocator.free(value);
    try step.text(field, value);
}
fn disconnect(connections: []?qt.QMetaObject__Connection) void {
    for (connections) |*entry| if (entry.*) |connection| {
        _ = qt.QObject.disconnect5(connection);
        connection.delete();
        entry.* = null;
    };
}
