//! Original Add Printer widget backed by the SDK's provider and TCP connections.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const Shared = @import("../native/shared.zig").Shared;
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;
const Object = qml.Object(Controller);
extern fn preform_find_printer_address(usize, qt.QObject, *const anyopaque, *Shared) callconv(.c) c_int;

pub fn register() !void {
    try qml.Object(Toast(false)).registerUncreatable("UI", "AddPrinterErrorToastModel");
    try qml.Object(Toast(true)).registerUncreatable("UI", "AddPrinterSuccessToastModel");
    if (native_context.pluginManager()) |manager| {
        inline for (.{ "printersListProvider", "formuleConnectionManager" }) |name| {
            const value = manager.property(name);
            value.delete();
        }
    } else |_| {}
    try Object.register("UI", "AddPrinterWidgetController");
}
fn Toast(comptime success: bool) type {
    return struct {
        object: qt.QObject,
        values: [3]qt.QVariant,
        const Self = @This();
        const names = if (success) .{ "printerName", "printerAddress", "message" } else .{"message"};
        pub fn describe(builder: qt.QMetaObjectBuilder) void {
            inline for (names) |name| {
                const property = builder.addProperty(name, "QString");
                property.setReadable(true);
                property.setWritable(false);
                property.setConstant(true);
                property.delete();
            }
        }
        pub fn init(object: qt.QObject) !*Self {
            const self = try allocator.create(Self);
            self.* = .{ .object = object, .values = .{ qt.QVariant.new24(""), qt.QVariant.new24(""), qt.QVariant.new24("") } };
            return self;
        }
        pub fn deinit(self: *Self) void {
            for (self.values) |value| value.delete();
            allocator.destroy(self);
        }
        pub fn dispatch(self: *Self, call: i32, index: i32, args: qml.Args) !void {
            if (call == qt.qobjectdefs_enums.Call.ReadProperty and index >= 0 and index < names.len)
                writeString(args[0].?, self.values[@intCast(index)]);
        }
    };
}
fn snapshot(comptime success: bool, values: [3]qt.QVariant) !?*anyopaque {
    const Backend = Toast(success);
    const Wrapper = qml.Object(Backend);
    const object = try Wrapper.create(null);
    const self = Wrapper.from(object);
    for (&self.values, values) |*target, value| {
        target.delete();
        target.* = qt.QVariant.new3(value);
    }
    qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.JavaScriptOwnership);
    return @ptrCast(object.ptr);
}
fn writeString(destination: *anyopaque, value: qt.QVariant) void {
    qt.QMetaType.destruct(Type.QString, destination);
    _ = qt.QMetaType.construct(Type.QString, destination, value.constData());
}
fn disconnect(connection: *?qt.QMetaObject__Connection) void {
    if (connection.*) |value| {
        _ = qt.QObject.disconnect5(value);
        value.delete();
        connection.* = null;
    }
}
const State = enum(i32) { initial, address, finding, success, failure };
const Signal = enum(i32) { resetInputFields, stateChanged, providersChanged, printerAdded };
const Method = enum(i32) {
    resetInputFields,
    stateChanged,
    providersChanged,
    printerAdded,
    onWorkflowInitiated,
    onEnterPrinterAddressCancelled,
    doFindPrinter,
    doFindPrinterCancelled,
    onDismissed,
    providerAdded,
    managerDestroyed,
    providerDestroyed,
    timerExpired,
};
const Field = enum(i32) { state, printerAddress, errorToastModel, successToastModel, formuleConnectionManager, printerListProvider };

pub const Controller = struct {
    object: qt.QObject,
    timer: qt.QTimer,
    state: State = .initial,
    operation: u64 = 0,
    address: qt.QVariant,
    error_text: qt.QVariant,
    printer_name: qt.QVariant,
    printer_label: qt.QVariant,
    manager: ?qt.QObject = null,
    provider: ?qt.QObject = null,
    watches: [2]?qt.QMetaObject__Connection = @splat(null),
    discovery: ?qt.QMetaObject__Connection = null,
    timeout: ?qt.QMetaObject__Connection = null,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (.{ "resetInputFields()", "stateChanged()", "providersChanged()", "printerAdded(QObject*)" }) |signature| {
            const signal = builder.addSignal(signature);
            signal.delete();
        }
        inline for (.{ "onWorkflowInitiated()", "onEnterPrinterAddressCancelled()", "doFindPrinter()", "doFindPrinterCancelled()", "onDismissed()", "providerAdded()", "managerDestroyed()", "providerDestroyed()", "timerExpired()" }) |signature| {
            const slot = builder.addSlot(signature);
            slot.delete();
        }
        inline for (.{
            .{ "state", "int", 1, false },
            .{ "printerAddress", "QString", 1, true },
            .{ "errorToastModel", "AddPrinterErrorToastModel*", 1, false },
            .{ "successToastModel", "AddPrinterSuccessToastModel*", 1, false },
            .{ "formuleConnectionManager", "PreForm::Formule::FormuleConnectionManager*", 2, true },
            .{ "printerListProvider", "PreForm::Printer::I_PrinterListProvider*", 2, true },
        }) |field| {
            const meta = qt.QMetaType.fromName(field[1]);
            defer meta.delete();
            const property = builder.addProperty4(field[0], field[1], meta, field[2]);
            property.setReadable(true);
            property.setWritable(field[3]);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Controller {
        const self = try allocator.create(Controller);
        self.* = .{
            .object = object,
            .timer = qt.QTimer.new2(object),
            .address = qt.QVariant.new24(""),
            .error_text = qt.QVariant.new24(""),
            .printer_name = qt.QVariant.new24(""),
            .printer_label = qt.QVariant.new24(""),
        };
        self.timer.setSingleShot(true);
        return self;
    }
    pub fn ready(self: *Controller) !void {
        self.timeout = qt.QObject.connect(self.timer, "2timeout()", self.object, "1timerExpired()");
    }
    pub fn deinit(self: *Controller) void {
        disconnect(&self.discovery);
        disconnect(&self.timeout);
        for (&self.watches) |*watch| disconnect(watch);
        self.timer.delete();
        inline for (.{ "address", "error_text", "printer_name", "printer_label" }) |name| @field(self, name).delete();
        allocator.destroy(self);
    }
    fn emit(self: *Controller, signal: Signal) void {
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
    fn setState(self: *Controller, value: State) void {
        if (self.state == value) return;
        self.state = value;
        self.emit(.stateChanged);
    }
    fn stop(self: *Controller) void {
        self.operation +%= 1;
        self.timer.stop();
        disconnect(&self.discovery);
    }
    fn cancel(self: *Controller) void {
        self.stop();
        self.setState(.initial);
    }
    fn find(self: *Controller) !Shared {
        const source = self.provider orelse return error.ExpectedPrinterListProvider;
        var result: Shared = .{};
        const library = try native_context.library();
        switch (preform_find_printer_address(library.base, source, self.address.constData().?, &result)) {
            0, 1 => return result,
            else => return error.NativePrinterAddressLookupFailed,
        }
    }
    fn checkFound(self: *Controller) !bool {
        var found = try self.find();
        const library = try native_context.library();
        defer found.release(library);
        const pointer = found.object orelse return false;
        const printer = qt.QObject{ .ptr = @ptrCast(pointer) };
        const name = printer.property("displayName");
        defer name.delete();
        const machine = printer.property("machineTypeModel");
        defer machine.delete();
        const label = try qml.invoke(try native_context.pluginManager(), "qml_getProductName(PreForm::MachineTypeModel)", &.{machine});
        defer label.delete();
        if (name.typeId() != Type.QString or label.typeId() != Type.QString) return error.ExpectedPrinterPresentation;
        self.stop();
        self.printer_name.swap(name);
        self.printer_label.swap(label);
        self.timer.start(5000);
        const operation = self.operation;
        self.setState(.success);
        if (self.operation != operation) return true;
        var argument: ?*anyopaque = pointer;
        var args = [_]?*anyopaque{ null, @ptrCast(&argument) };
        Object.emit(self.object, @intFromEnum(Signal.printerAdded), &args);
        return true;
    }
    fn start(self: *Controller) !void {
        const provider = self.provider orelse return error.ExpectedPrinterListProvider;
        const manager = self.manager orelse return error.ExpectedFormuleConnectionManager;
        self.stop();
        if (try self.checkFound()) return;
        const operation = self.operation;
        if (provider.metaObject().indexOfSignal("addedPrinter(nn_shared_ptr<Printer::I_Printer>)") < 0)
            return error.NativePrinterDiscoverySignalUnavailable;
        self.discovery = qt.QObject.connect(provider, "2addedPrinter(nn_shared_ptr<Printer::I_Printer>)", self.object, "1providerAdded()");
        self.timer.start(20000);
        self.state = .finding;
        const result = try qml.invoke(manager, "addFormuleTcpConnection(QString)", &.{self.address});
        result.delete();
        if (self.operation == operation) self.emit(.stateChanged);
    }
    fn expire(self: *Controller) !void {
        if (self.state == .finding) {
            disconnect(&self.discovery);
            const address = self.address.toString(allocator);
            defer allocator.free(address);
            const text = try std.fmt.allocPrint(allocator, "Failed to connect to ({s})", .{address});
            defer allocator.free(text);
            self.error_text.delete();
            self.error_text = qt.QVariant.new24(text);
            self.timer.start(5000);
            self.setState(.failure);
        } else if (self.state == .success or self.state == .failure) self.cancel();
    }
    fn successText(self: *Controller) !qt.QVariant {
        const template = qt.QCoreApplication.translate(allocator, "PreForm::UI::AddPrinterSuccessToastModel", "Connected to %1 (%2)");
        defer allocator.free(template);
        const name = self.printer_name.toString(allocator);
        defer allocator.free(name);
        const label = self.printer_label.toString(allocator);
        defer allocator.free(label);
        const first = try std.mem.replaceOwned(u8, allocator, template, "%1", name);
        defer allocator.free(first);
        const text = try std.mem.replaceOwned(u8, allocator, first, "%2", label);
        defer allocator.free(text);
        return qt.QVariant.new24(text);
    }
    fn setProvider(self: *Controller, comptime manager: bool, value: ?qt.QObject) !void {
        const target = if (manager) &self.manager else &self.provider;
        if (value) |object| {
            if (!object.inherits(if (manager) "PreForm::Formule::FormuleConnectionManager" else "PreForm::Printer::I_PrinterListProvider"))
                return error.ExpectedPrinterDiscoveryProvider;
        }
        if (target.*) |previous| {
            if (value) |next| if (previous.ptr == next.ptr) return;
        } else if (value == null) return;
        self.cancel();
        const watch = &self.watches[if (manager) 0 else 1];
        disconnect(watch);
        target.* = value;
        if (value) |object| watch.* = qt.QObject.connect(object, "2destroyed()", self.object, if (manager) "1managerDestroyed()" else "1providerDestroyed()");
        self.emit(.providersChanged);
    }
    pub fn dispatch(self: *Controller, call: i32, index: i32, args: qml.Args) !void {
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) switch (std.enums.fromInt(Field, index) orelse return) {
            .state => qml.arg(i32, args, 0).* = @intFromEnum(self.state),
            .printerAddress => writeString(args[0].?, self.address),
            .errorToastModel => qml.arg(?*anyopaque, args, 0).* = try snapshot(false, .{ self.error_text, self.error_text, self.error_text }),
            .successToastModel => {
                const message = try self.successText();
                defer message.delete();
                qml.arg(?*anyopaque, args, 0).* = try snapshot(true, .{ self.printer_name, self.printer_label, message });
            },
            .formuleConnectionManager, .printerListProvider => |field| {
                const value = if (field == .formuleConnectionManager) self.manager else self.provider;
                qml.arg(?*anyopaque, args, 0).* = if (value) |object| @ptrCast(object.ptr) else null;
            },
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) switch (std.enums.fromInt(Field, index) orelse return) {
            .printerAddress => {
                const value = qml.variant(Type.QString, args[0].?);
                defer value.delete();
                const meta = value.metaType();
                defer meta.delete();
                if (meta.equals(self.address.constData(), value.constData())) return;
                self.address.swap(value);
                self.emit(.stateChanged);
            },
            .formuleConnectionManager, .printerListProvider => |field| {
                const pointer = qml.arg(?*anyopaque, args, 0).*;
                const value: ?qt.QObject = if (pointer) |address| .{ .ptr = @ptrCast(address) } else null;
                if (field == .formuleConnectionManager) try self.setProvider(true, value) else try self.setProvider(false, value);
            },
            else => {},
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (std.enums.fromInt(Method, index) orelse return) {
            .resetInputFields => self.emit(.resetInputFields),
            .stateChanged => self.emit(.stateChanged),
            .providersChanged => self.emit(.providersChanged),
            .printerAdded => Object.emit(self.object, @intFromEnum(Signal.printerAdded), args[0..2]),
            .onWorkflowInitiated => {
                self.stop();
                const operation = self.operation;
                self.state = .address;
                self.emit(.resetInputFields);
                if (self.operation == operation) self.emit(.stateChanged);
            },
            .onEnterPrinterAddressCancelled, .doFindPrinterCancelled, .onDismissed => self.cancel(),
            .doFindPrinter => try self.start(),
            .providerAdded => if (self.state == .finding) {
                _ = try self.checkFound();
            },
            .managerDestroyed, .providerDestroyed => |method| {
                const manager = method == .managerDestroyed;
                if (manager) self.manager = null else self.provider = null;
                disconnect(&self.watches[if (manager) 0 else 1]);
                self.cancel();
                self.emit(.providersChanged);
            },
            .timerExpired => try self.expire(),
        };
    }
};
