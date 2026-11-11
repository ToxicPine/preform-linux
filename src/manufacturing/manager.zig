//! Original Form Now quote state and native upload-task factory.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const relay = @import("../qt/relay.zig");
const native_context = @import("../native/context.zig");
const session = @import("../dashboard/session.zig");
const Snapshot = @import("scene.zig").Snapshot;
const backend = @import("backend.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(QuoteManager);
const Property = enum(i32) { quoteRequestsEnabled, quoteAvailable, quoteUnavailableMessage, estimatedPrice, estimatedLeadTime_days, customQuoteText, isQuoteUpdating, materialSupported };
const Signal = enum(i32) { quoteAvailableChanged, quoteUnavailableMessageChanged, estimatedPriceChanged, estimatedLeadTimeDaysChanged, customQuoteTextChanged, isQuoteUpdatingChanged, materialSupportedChanged };
const Method = enum(i32) { qml_setDashboardConnectionManager = std.enums.values(Signal).len, qml_startQuoteRecalculation, qml_sceneUpdateHandler, qml_makeManufacturingQuoteUploadTask };
const properties = .{
    .{ Property.quoteRequestsEnabled, "bool", null },
    .{ Property.quoteAvailable, "bool", Signal.quoteAvailableChanged },
    .{ Property.quoteUnavailableMessage, "QString", Signal.quoteUnavailableMessageChanged },
    .{ Property.estimatedPrice, "float", Signal.estimatedPriceChanged },
    .{ Property.estimatedLeadTime_days, "int", Signal.estimatedLeadTimeDaysChanged },
    .{ Property.customQuoteText, "QString", Signal.customQuoteTextChanged },
    .{ Property.isQuoteUpdating, "bool", Signal.isQuoteUpdatingChanged },
    .{ Property.materialSupported, "bool", Signal.materialSupportedChanged },
};
const methods = .{
    .{ Method.qml_setDashboardConnectionManager, "(WebDashboard::DashboardConnectionManager*)", "void", .{"dashboardConnectionManager"} },
    .{ Method.qml_startQuoteRecalculation, "()", "void", .{} },
    .{ Method.qml_sceneUpdateHandler, "(PreForm::Core::QmlScene*,knobs::MaterialProvider*)", "void", .{ "rawScene", "rawKnobs" } },
    .{ Method.qml_makeManufacturingQuoteUploadTask, "(PreForm::Core::QmlScene*,knobs::MaterialProvider*,PreForm::Task::U_UrlResult*)", "PreForm::Task::TaskHandle*", .{ "rawScene", "rawKnobs", "futureUrlResult" } },
};

pub fn createSingleton() !qt.QObject {
    // MOC retains this namespace-relative spelling in the desktop method.
    const dashboard_type = qt.QMetaType.fromName(session.manager_class ++ "*");
    defer dashboard_type.delete();
    if (!dashboard_type.isValid()) return error.NativeDashboardPointerTypeUnavailable;
    qt.QMetaType.registerNormalizedTypedef("WebDashboard::DashboardConnectionManager*", dashboard_type);
    const library = try native_context.library();
    if (abi.preform_register_meta_type(library.pointer(*const anyopaque, @import("server_registry").lifecycle.task_handle_pointer_type)) <= 0)
        return error.NativeTaskHandleTypeUnavailable;
    try Object.registerUncreatable("LibPreForm.Native", "ManufacturingQuoteManager");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("FormNow", "Manager", @ptrCast(object.ptr), null) < 0)
        return error.ManufacturingManagerRegistrationFailed;
    return object;
}

const Values = struct {
    quoteRequestsEnabled: bool = false,
    quoteAvailable: bool = false,
    quoteUnavailableMessage: []const u8 = "",
    estimatedPrice: f32 = 0,
    estimatedLeadTime_days: i32 = 0,
    customQuoteText: []const u8 = "",
    isQuoteUpdating: bool = false,
    materialSupported: bool = true,
};

const QuoteManager = struct {
    pub const qt_class_name = "PreForm::FormNow::ManufacturingQuoteManager";
    object: qt.QObject,
    values: Values = .{},
    network: backend.Backend,
    pending: ?*backend.QuoteRequest = null,
    snapshot: ?Snapshot = null,
    material_identity: []const u8 = "",
    dashboard: ?qt.QObject = null,
    dashboard_context: ?qt.QObject = null,
    quote_generation: u64 = 0,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Signal)) |signal| {
            const descriptor = builder.addSignal(@tagName(signal) ++ "()");
            descriptor.delete();
        }
        inline for (methods, 0..) |method, index| {
            comptime std.debug.assert(@intFromEnum(method[0]) == std.enums.values(Signal).len + index);
            const descriptor = builder.addMethod2(@tagName(method[0]) ++ method[1], method[2]);
            descriptor.setParameterNames(allocator, &method[3]);
            descriptor.delete();
        }
        inline for (properties, 0..) |property, index| {
            comptime std.debug.assert(@intFromEnum(property[0]) == index);
            const notify = if (property[0] == .quoteRequestsEnabled) -1 else @intFromEnum(property[2]);
            const descriptor = builder.addProperty32(@tagName(property[0]), property[1], notify);
            descriptor.setReadable(true);
            descriptor.setWritable(property[0] == .quoteRequestsEnabled);
            descriptor.setStdCppSet(property[0] == .quoteRequestsEnabled);
            descriptor.setDesignable(true);
            descriptor.setStored(true);
            descriptor.delete();
        }
    }

    pub fn init(object: qt.QObject) !*QuoteManager {
        const self = try allocator.create(QuoteManager);
        errdefer allocator.destroy(self);
        self.* = .{ .object = object, .network = try backend.Backend.init(allocator) };
        return self;
    }

    pub fn deinit(self: *QuoteManager) void {
        if (self.pending) |pending| pending.deinit();
        self.disconnectDashboard();
        if (self.snapshot) |snapshot| snapshot.deinit();
        self.network.deinit();
        allocator.free(self.material_identity);
        allocator.free(self.values.quoteUnavailableMessage);
        allocator.free(self.values.customQuoteText);
        allocator.destroy(self);
    }

    fn update(self: *QuoteManager, comptime property: Property, value: anytype) !void {
        const current = &@field(self.values, @tagName(property));
        if (comptime property == .quoteUnavailableMessage or property == .customQuoteText) {
            if (std.mem.eql(u8, current.*, value)) return;
            const owned = try allocator.dupe(u8, value);
            allocator.free(current.*);
            current.* = owned;
        } else {
            if (current.* == value) return;
            current.* = value;
        }
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(properties[@intFromEnum(property)][2]), &args);
    }

    fn disconnectDashboard(self: *QuoteManager) void {
        if (self.dashboard_context) |context| context.delete();
        self.dashboard_context = null;
        self.dashboard = null;
    }

    fn setDashboard(self: *QuoteManager, dashboard: ?qt.QObject) !void {
        if (dashboard) |value| if (!value.inherits(session.manager_class)) return error.ExpectedDashboardConnectionManager;
        self.disconnectDashboard();
        self.dashboard = dashboard;
        if (dashboard) |value| {
            const context = qt.QObject.new2(self.object);
            self.dashboard_context = context;
            if (!relay.onSignal(value, "isLoggedInChanged()", context, self, "manufacturing_manager", recalculate) or
                !relay.onSignal(value, "destroyed(QObject*)", context, self, "manufacturing_manager", dashboardDestroyed))
                return error.ManufacturingDashboardConnectionFailed;
        }
    }

    fn dashboardDestroyed(self: *QuoteManager) void {
        self.dashboard = null;
    }

    fn token(self: *QuoteManager) ![]const u8 {
        return if (self.dashboard) |dashboard| session.accessToken(dashboard, allocator) else allocator.dupe(u8, "");
    }

    /// Rebuild cancels even a running quote, but geometry-only updates do not
    /// start its replacement. Existing amounts remain until a reply replaces them.
    fn rebuild(self: *QuoteManager) !bool {
        self.quote_generation +%= 1;
        const generation = self.quote_generation;
        if (self.pending) |pending| {
            self.pending = null;
            pending.deinit();
        }
        try self.update(.isQuoteUpdating, false);
        if (generation != self.quote_generation) return false;
        if (!self.values.quoteRequestsEnabled) {
            try self.update(.quoteAvailable, false);
            if (generation != self.quote_generation) return false;
            return false;
        }
        if (self.snapshot == null or try self.snapshot.?.visibleCount() == 0) {
            try self.update(.quoteAvailable, false);
            if (generation != self.quote_generation) return false;
            const message = qt.QCoreApplication.translate(allocator, "QObject", "Import Model for Instant Quote");
            defer allocator.free(message);
            try self.update(.quoteUnavailableMessage, message);
            return false;
        }
        return true;
    }

    fn startQuote(self: *QuoteManager) !void {
        const snapshot = self.snapshot orelse return;
        const description = try snapshot.description(1);
        defer description.delete();
        const access_token = try self.token();
        defer allocator.free(access_token);
        self.pending = try self.network.startQuote(description, access_token, quoted, self);
        try self.update(.isQuoteUpdating, true);
    }

    fn recalculate(self: *QuoteManager) !void {
        if (try self.rebuild()) try self.startQuote();
    }

    fn setEnabled(self: *QuoteManager, enabled: bool) !void {
        if (self.values.quoteRequestsEnabled == enabled) return;
        self.values.quoteRequestsEnabled = enabled;
        try self.recalculate();
    }

    fn sceneUpdated(self: *QuoteManager, scene: qt.QObject, knobs: qt.QObject) !void {
        const captured = try Snapshot.capture(try native_context.library(), scene, knobs);
        const identity = materialIdentity(captured.archive.scene) catch |failure| {
            captured.deinit();
            return failure;
        };
        const changed = !std.mem.eql(u8, self.material_identity, identity);
        if (self.snapshot) |previous| previous.deinit();
        self.snapshot = captured;
        allocator.free(self.material_identity);
        self.material_identity = identity;
        const prepared = try self.rebuild();
        const generation = self.quote_generation;
        if (changed) {
            try self.update(.materialSupported, true);
            if (prepared and generation == self.quote_generation) try self.startQuote();
        }
    }

    fn applyQuote(self: *QuoteManager, generation: u64, available: bool, message: []const u8, price: f32, lead_days: i32, custom_text: []const u8) !bool {
        inline for (.{
            .{ Property.quoteAvailable, available },
            .{ Property.quoteUnavailableMessage, message },
            .{ Property.estimatedPrice, price },
            .{ Property.estimatedLeadTime_days, lead_days },
            .{ Property.customQuoteText, custom_text },
            .{ Property.isQuoteUpdating, false },
        }) |field| {
            // A property observer may start another quote synchronously. Its
            // result and updating state belong to that newer generation.
            if (generation != self.quote_generation) return false;
            try self.update(field[0], field[1]);
        }
        return generation == self.quote_generation;
    }

    fn quoted(data: *anyopaque, result: backend.QuoteResult) void {
        const self: *QuoteManager = @ptrCast(@alignCast(data));
        const pending = self.pending orelse return;
        self.pending = null;
        defer pending.deinit();
        self.applyReply(result, self.quote_generation) catch |failure| relay.serviceFailed("manufacturing_manager", failure);
    }

    fn applyReply(self: *QuoteManager, result: backend.QuoteResult, generation: u64) !void {
        switch (result) {
            .reply => |reply| switch (reply) {
                .quoted => |quote| {
                    if (try self.applyQuote(generation, true, "", quote.price, quote.lead_time_days, quote.custom_text))
                        try self.update(.materialSupported, true);
                },
                .rejected => |rejection| {
                    const message = if (rejection.material_unsupported)
                        qt.QCoreApplication.translate(allocator, "QObject", "The selected material is not available for ordering through Form Now.")
                    else
                        try allocator.dupe(u8, rejection.message);
                    defer allocator.free(message);
                    if (try self.applyQuote(generation, false, message, 0, 0, ""))
                        try self.update(.materialSupported, !rejection.material_unsupported);
                },
            },
            .failed => |failure| {
                _ = try self.applyQuote(generation, false, if (failure.message.len > 0) failure.message else @errorName(failure.code), 0, 0, "");
            },
        }
    }

    pub fn dispatch(self: *QuoteManager, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => inline for (std.enums.values(Property)) |property| {
                if (index == @intFromEnum(property)) {
                    const value = @field(self.values, @tagName(property));
                    if (comptime property == .quoteUnavailableMessage or property == .customQuoteText) {
                        const text = qt.QVariant.new24(value);
                        defer text.delete();
                        try qml.store(args[0], qt.qmetatype_enums.Type.QString, text);
                    } else qml.arg(@TypeOf(value), args, 0).* = value;
                    return;
                }
            },
            qt.qobjectdefs_enums.Call.WriteProperty => if (index == @intFromEnum(Property.quoteRequestsEnabled)) try self.setEnabled(qml.arg(bool, args, 0).*),
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => {
                if (index < std.enums.values(Signal).len) return;
                switch (@as(Method, @enumFromInt(index))) {
                    .qml_setDashboardConnectionManager => {
                        const pointer = qml.arg(?*anyopaque, args, 1).*;
                        try self.setDashboard(if (pointer) |value| .{ .ptr = @ptrCast(value) } else null);
                    },
                    .qml_startQuoteRecalculation => try self.recalculate(),
                    .qml_sceneUpdateHandler => try self.sceneUpdated(try objectArgument(args, 1), try objectArgument(args, 2)),
                    .qml_makeManufacturingQuoteUploadTask => {
                        const configured = try native_context.get();
                        const access_token = try self.token();
                        defer allocator.free(access_token);
                        const task = try @import("task.zig").create(configured.library, configured.api, try objectArgument(args, 1), try objectArgument(args, 2), try objectArgument(args, 3), access_token);
                        qt.QJSEngine.setObjectOwnership(task, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
                        qml.arg(?*anyopaque, args, 0).* = @ptrCast(task.ptr);
                    },
                }
            },
            else => {},
        }
    }
};

fn objectArgument(args: qml.Args, index: usize) !qt.QObject {
    const pointer = qml.arg(?*anyopaque, args, index).* orelse return error.MissingManufacturingObject;
    return .{ .ptr = @ptrCast(pointer) };
}

fn materialIdentity(scene: qt.QObject) ![]const u8 {
    const material_scene = scene.property("material_SceneKnobs");
    defer material_scene.delete();
    const machine = try qml.pointerGadgetProperty(material_scene, "identifier_machineTypeId");
    defer machine.delete();
    const material = try qml.pointerGadgetProperty(material_scene, "identifier_materialCode");
    defer material.delete();
    const machine_text = machine.toString(allocator);
    defer allocator.free(machine_text);
    const material_text = material.toString(allocator);
    defer allocator.free(material_text);
    return std.fmt.allocPrint(allocator, "{s}/{s}", .{ machine_text, material_text });
}
