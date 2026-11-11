//! Printer details over a retained SDK printer and live native state.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../../qt/object.zig");
const base = @import("info.zig");
const data = @import("data.zig");
const native_context = @import("../../native/context.zig");
const Shared = @import("../../native/shared.zig").Shared;
const Library = @import("../../native/abi.zig").Library;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Model);
const Method = enum(i32) { dataChanged, on_printerInformationChanged, providerDestroyed };
const Field = enum(i32) {
    productName,
    remotePrintStatus,
    showRemotePrintStatus,
    cameraStatus,
    showCameraStatus,
    firmwareVersion,
    fleetGroupName,
    fleetGroupLink,
    firmwareUpdateButtonTooltip,
    firmwareUpdateButtonText,
    firmwareUpdateButtonIcon,
};
const context = "PreForm::UI::JobSetup::CoreDeviceInfoModel";

pub fn register() !void {
    try data.registerTypes();
    try base.register();
    try Object.registerUncreatable("UI.JobSetup", "CoreDeviceInfoModel");
}
pub fn create(parent: qt.QObject, provider: qt.QObject, printer: qt.QObject) !*Model {
    const library = try native_context.library();
    var retained = try data.retain(provider, printer);
    defer retained.release(library);
    const is_queue = printer.property("isCloudQueue");
    defer is_queue.delete();
    if (is_queue.toBool()) return error.ExpectedIndividualPrinter;
    const object = try Object.create(parent);
    errdefer object.delete();
    const self = Object.from(object);
    const snapshot = try data.read(provider, printer);
    defer snapshot.delete();
    const product = try field(snapshot, "productName");
    self.product.delete();
    self.product = product;
    self.snapshot.delete();
    self.snapshot = qt.QVariant.new3(snapshot);
    self.remote_supported = try boolean(printer, "canBeRemotePrintEnabled");
    self.provider = provider;
    self.printer = retained;
    self.library = library;
    retained = .{};
    self.connections = .{
        qt.QObject.connect(printer, "2stateChanged()", object, "1on_printerInformationChanged()"),
        qt.QObject.connect(provider, "2destroyed(QObject*)", object, "1providerDestroyed()"),
    };
    return self;
}
fn field(snapshot: qt.QVariant, name: []const u8) !qt.QVariant {
    var values = snapshot.toMap(allocator);
    defer {
        for (values.keys()) |key| allocator.free(key);
        for (values.values()) |value| value.delete();
        values.deinit(allocator);
    }
    return qt.QVariant.new3(values.get(name) orelse return error.NativePrinterInformationFieldMissing);
}
fn boolean(printer: qt.QObject, name: [:0]const u8) !bool {
    const value = printer.property(name);
    defer value.delete();
    if (value.typeId() != qt.qmetatype_enums.Type.Bool) return error.NativePrinterBooleanUnavailable;
    return value.toBool();
}
fn translated(source: [:0]const u8) qt.QVariant {
    const text = qt.QCoreApplication.translate(allocator, context, source);
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}
fn status(source: [:0]const u8, comment: [:0]const u8) qt.QVariant {
    const text = qt.QCoreApplication.translate3(allocator, "QObject", source, comment);
    defer allocator.free(text);
    return qt.QVariant.new24(text);
}

pub const Model = struct {
    base: base.Model,
    printer: Shared = .{},
    // QML may outlive the configured native context; release with the
    // library that issued the reference.
    library: ?Library = null,
    provider: qt.QObject = .{ .ptr = null },
    connections: [2]?qt.QMetaObject__Connection = @splat(null),
    product: qt.QVariant,
    snapshot: qt.QVariant,
    remote_supported: bool = false,
    version_pattern: qt.QRegularExpression,

    pub const Base = base.Object;
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |name| {
            const signature = @tagName(name) ++ "()";
            const method = if (name == .dataChanged) builder.addSignal(signature) else builder.addSlot(signature);
            if (name != .dataChanged) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.delete();
        }
        inline for (std.enums.values(Field)) |name| {
            const type_name = switch (name) {
                .productName => "PreForm::ProductName",
                .showRemotePrintStatus, .showCameraStatus => "bool",
                else => "QString",
            };
            const constant = name == .productName or name == .showRemotePrintStatus;
            const meta = qt.QMetaType.fromName(type_name);
            defer meta.delete();
            const property = builder.addProperty4(@tagName(name), type_name, meta, if (constant) -1 else @intFromEnum(Method.dataChanged));
            property.setReadable(true);
            property.setWritable(false);
            property.setConstant(constant);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Model {
        const self = try allocator.create(Model);
        self.* = .{
            .base = base.Model.initialize(object),
            .product = qt.QVariant.new(),
            .snapshot = qt.QVariant.new(),
            .version_pattern = qt.QRegularExpression.new2("^(?:rc-)?([0-9]+)\\.([0-9]+)\\.([0-9]+)(?:-[0-9]+)?$"),
        };
        self.base.visible = true;
        self.base.title.delete();
        self.base.title = translated("Printer Details");
        const url = qt.QUrl.new3("qrc:/qt/qml/UI/JobSetup/SidePanel/CoreDeviceInfoView.qml");
        defer url.delete();
        self.base.component.delete();
        self.base.component = qml.variant(qt.qmetatype_enums.Type.QUrl, @ptrCast(url.ptr));
        return self;
    }
    pub fn deinit(self: *Model) void {
        for (self.connections) |entry| if (entry) |connection| {
            _ = qt.QObject.disconnect5(connection);
            connection.delete();
        };
        if (self.library) |library| self.printer.release(library);
        self.product.delete();
        self.snapshot.delete();
        self.version_pattern.delete();
        self.base.release();
        allocator.destroy(self);
    }
    fn source(self: *Model) !qt.QObject {
        return .{ .ptr = @ptrCast(self.printer.object orelse return error.DeviceInformationNotInitialized) };
    }
    fn enabled(value: bool) qt.QVariant {
        return if (value) status("Enabled", "Device Status is Enabled") else status("Disabled", "Device Status is Disabled");
    }
    fn firmware(self: *Model) !qt.QVariant {
        const raw = try field(self.snapshot, "rawFirmwareVersion");
        defer raw.delete();
        const text = raw.toString(allocator);
        defer allocator.free(text);
        const match = self.version_pattern.match(text);
        defer match.delete();
        if (!match.hasMatch()) return qt.QVariant.new3(raw);
        var parts: [3][]const u8 = undefined;
        inline for (0..3) |index| parts[index] = match.captured1(allocator, index + 1);
        defer for (parts) |part| allocator.free(part);
        const version = try std.fmt.allocPrint(allocator, "{s}.{s}.{s}", .{ parts[0], parts[1], parts[2] });
        defer allocator.free(version);
        return qt.QVariant.new24(version);
    }
    fn group(self: *Model, link: bool) !qt.QVariant {
        const present = try field(self.snapshot, "hasGroup");
        defer present.delete();
        if (!present.toBool()) return if (link) qt.QVariant.new24("") else translated("None");
        if (!link) return field(self.snapshot, "groupName");
        const id = try field(self.snapshot, "groupId");
        defer id.delete();
        return base.groupLink(id);
    }
    fn read(self: *Model, name: Field) !qt.QVariant {
        const printer = try self.source();
        return switch (name) {
            .productName => qt.QVariant.new3(self.product),
            .showRemotePrintStatus => qt.QVariant.new8(self.remote_supported),
            .remotePrintStatus => if (try boolean(printer, "isVirtual")) status("--", "Device is virtual") else enabled(try boolean(printer, "hasRemotePrintEnabled")),
            .cameraStatus => value: {
                if (try boolean(printer, "isVirtual")) break :value status("--", "Device is virtual");
                if (!try boolean(printer, "hasCameraStatus")) break :value status("Unknown", "Device Status is not reported");
                break :value enabled(try boolean(printer, "cameraEnabled"));
            },
            .showCameraStatus => value: {
                const machine = printer.property("machineTypeModel");
                defer machine.delete();
                break :value qt.QVariant.new8((try @import("../../printers/types.zig").cameraPolicy(machine)).snapshot_mode);
            },
            .firmwareVersion => if (try boolean(printer, "isVirtual")) status("--", "Device is virtual") else self.firmware(),
            .fleetGroupName => self.group(false),
            .fleetGroupLink => self.group(true),
            .firmwareUpdateButtonTooltip => value: {
                if (!try boolean(printer, "isConnected"))
                    break :value translated("Updating firmware not supported for disconnected devices, please connect via USB or local network.");
                if (try boolean(printer, "isRemote"))
                    break :value translated("Updating firmware not supported for remote devices, please connect via USB or local network.");
                if (!try boolean(printer, "canAcceptFirmwareUpdateNow"))
                    break :value translated("Updating firmware not currently available for this device.");
                break :value translated("Update Firmware");
            },
            .firmwareUpdateButtonText => translated(if (try boolean(printer, "isFirmwareBuildNumLowerThanPreform")) "Update Required" else "Update Firmware"),
            .firmwareUpdateButtonIcon => value: {
                if (try boolean(printer, "isFirmwareBuildNumLowerThanPreform"))
                    break :value qt.QVariant.new24("qrc:/lib/UI/icons/update-available");
                if (try boolean(printer, "canAcceptFirmwareUpdateNow") and !try boolean(printer, "isRemote"))
                    break :value qt.QVariant.new24("qrc:/icons/buttons/update_firmware");
                break :value qt.QVariant.new24("qrc:/icons/buttons/update_firmware_disabled");
            },
        };
    }
    pub fn dispatch(self: *Model, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            const value = try self.read(std.enums.fromInt(Field, index) orelse return);
            defer value.delete();
            qt.QMetaType.destruct(value.typeId(), args[0].?);
            _ = qt.QMetaType.construct(value.typeId(), args[0].?, value.constData());
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (std.enums.fromInt(Method, index) orelse return) {
            .dataChanged, .on_printerInformationChanged => |method| {
                if (method == .on_printerInformationChanged) {
                    const next = try data.read(self.provider, try self.source());
                    self.snapshot.delete();
                    self.snapshot = next;
                }
                var signal_args = [_]?*anyopaque{null};
                Object.emit(self.base.object, @intFromEnum(Method.dataChanged), &signal_args);
            },
            .providerDestroyed => self.provider.ptr = null,
        };
    }
};
