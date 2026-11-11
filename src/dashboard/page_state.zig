//! Original page navigation over the SDK's account state and OAuth validation.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const relay = @import("../qt/relay.zig");
const native = @import("../native/abi.zig");
const Shared = @import("../native/shared.zig").Shared;
const allocator = std.heap.c_allocator;
const Object = qml.Object(Manager);
const enum_name = "PreForm::LibPreForm::PreFormAppState::PageState";
const enum_owner = "PreForm::LibPreForm::PreFormAppState::PageStateEnum";
const manager_class = "PreForm::WebDashboard::DashboardConnectionManager";
const Method = enum(i32) { currentStateChanged, qml_requestHome, qml_requestLogin, qml_requestDashboard };
pub const State = enum(i32) { Home, Login, Dashboard, JobSetup, PrintSettingsEditor };
/// Creation borrows this reference, then retains an independent SDK owner.
pub const Reference = struct { library: native.Library, manager: Shared };
var enum_type: i32 = 0;
extern fn preform_dashboard_login_url(usize, qt.QObject, *const anyopaque) callconv(.c) c_int;

fn register() !void {
    if (enum_type != 0) return;
    const type_id = abi.preform_register_enum_type(enum_name, false);
    if (type_id <= 0) return error.PageStateTypeRegistrationFailed;
    const builder = qt.QMetaObjectBuilder.new();
    defer builder.delete();
    builder.setClassName(enum_owner);
    builder.setSuperClass(qt.QMetaObject{ .ptr = null });
    builder.setFlags(4);
    const enumeration = builder.addEnumerator("PageState");
    defer enumeration.delete();
    enumeration.setIsScoped(true);
    const type_info = qt.QMetaType.new4(type_id);
    defer type_info.delete();
    enumeration.setMetaType(type_info);
    inline for (std.enums.values(State)) |state| _ = enumeration.addKey(@tagName(state), @intFromEnum(state));
    // Qt retains enum metadata for the process lifetime, as MOC's static data.
    const meta = builder.toMetaObject();
    if (!abi.preform_set_enum_owner(type_id, @ptrCast(meta.ptr))) return error.PageStateEnumOwnerUnavailable;
    if (qt.qqml_h.qmlRegisterUncreatableMetaObject(meta, "LibPreForm", 1, 0, "PageState", "This type provides page states") < 0)
        return error.PageStateEnumRegistrationFailed;
    try Object.registerUncreatable("LibPreForm.Native", "PageStateManagerObject");
    enum_type = type_id;
}

pub fn create(reference: *const Reference, cache: qt.QObject) !qt.QObject {
    if (reference.manager.object == null or reference.manager.control == null)
        return error.NativeDashboardReferenceUnavailable;
    const manager = qt.QObject{ .ptr = @ptrCast(reference.manager.object.?) };
    if (!manager.inherits(manager_class)) return error.ExpectedDashboardManager;
    if (!cache.inherits("PreForm::LibPreForm::PreFormFileOpenEventCache")) return error.ExpectedFileOpenCache;
    try register();
    const object = try Object.create(null);
    errdefer object.delete();
    const self = Object.from(object);
    self.reference = .{ .library = reference.library, .manager = reference.manager.clone(reference.library) };
    self.cache = cache;
    self.initial = initialState(manager);
    self.current = self.initial;
    if (!relay.onSignal(manager, "loggedIn()", object, self, "PageStateManager", Manager.loggedIn) or
        !relay.onSignal(cache, "hasNewLoginUrl()", object, self, "PageStateManager", Manager.loginUrl))
        return error.PageStateConnectionFailed;
    return object;
}

pub fn createSingleton(reference: *const Reference, cache: qt.QObject) !qt.QObject {
    const object = try create(reference, cache);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("LibPreForm.Native", "PageStateManager", @ptrCast(object.ptr), null) < 0)
        return error.PageStateManagerRegistrationFailed;
    return object;
}

fn initialState(manager: qt.QObject) State {
    const user_info = manager.property("userInfo");
    defer user_info.delete();
    if (!user_info.isNull()) return .Home;
    const settings = qt.QSettings.new5();
    defer settings.delete();
    settings.beginGroup("UiPreferencesRegistry");
    const default_enabled = qt.QVariant.new8(true);
    defer default_enabled.delete();
    const enabled = settings.value("loginScreenOnStart", default_enabled);
    defer enabled.delete();
    if (!enabled.toBool()) return .Home;
    const default_until = qt.QVariant.new6(0);
    defer default_until.delete();
    const until = settings.value("loginScreenDismissedUntil", default_until);
    defer until.delete();
    const timestamp = until.toLongLong();
    return if (timestamp != 0 and qt.QDateTime.currentMSecsSinceEpoch() < timestamp) .Home else .Login;
}

const Manager = struct {
    pub const qt_class_name = "PreForm::LibPreForm::PreFormAppState::PageStateManager";
    object: qt.QObject,
    reference: ?Reference = null,
    cache: qt.QObject = .{ .ptr = null },
    initial: State = .Home,
    current: State = .Home,
    pending_dashboard: bool = false,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const signal = builder.addSignal("currentStateChanged()");
        signal.delete();
        inline for (.{ Method.qml_requestHome, Method.qml_requestLogin, Method.qml_requestDashboard }) |method_name| {
            const method = builder.addMethod2(@tagName(method_name) ++ "()", "void");
            method.delete();
        }
        inline for (.{ "initialState", "currentState" }, 0..) |name, index| {
            const property = builder.addProperty32(name, enum_name, if (index == 0) -1 else 0);
            property.setReadable(true);
            property.setWritable(false);
            property.setEnumOrFlag(true);
            property.setConstant(index == 0);
            property.setDesignable(true);
            property.setStored(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Manager {
        const self = try allocator.create(Manager);
        self.* = .{ .object = object };
        return self;
    }
    pub fn deinit(self: *Manager) void {
        if (self.reference) |*reference| reference.manager.release(reference.library);
        allocator.destroy(self);
    }
    fn manager(self: *Manager) qt.QObject {
        return .{ .ptr = @ptrCast(self.reference.?.manager.object.?) };
    }
    fn loggedIn(self: *Manager) void {
        if (self.current != .Login) return;
        const destination: State = if (self.pending_dashboard) .Dashboard else .Home;
        self.pending_dashboard = false;
        self.set(destination);
    }
    fn loginUrl(self: *Manager) !void {
        if (self.current != .Login) return;
        const url = try qml.invoke(self.cache, "getLoginUrl()", &.{});
        defer url.delete();
        if (url.typeId() != qt.qmetatype_enums.Type.QUrl) return error.ExpectedLoginUrl;
        if (preform_dashboard_login_url(self.reference.?.library.base, self.manager(), url.constData().?) != 1)
            return error.NativeDashboardLoginUrlFailed;
    }
    fn set(self: *Manager, state: State) void {
        if (self.current == state) return;
        self.current = state;
        var args = [_]?*anyopaque{null};
        Object.emit(self.object, 0, &args);
    }
    fn isLoggedIn(self: *Manager) bool {
        const value = self.manager().property("isLoggedIn");
        defer value.delete();
        return value.toBool();
    }
    pub fn dispatch(self: *Manager, call: i32, index: i32, args: qml.Args) !void {
        switch (call) {
            qt.qobjectdefs_enums.Call.ReadProperty => if (qml.result(i32, args)) |result| {
                result.* = @intFromEnum(if (index == 0) self.initial else self.current);
            },
            qt.qobjectdefs_enums.Call.InvokeMetaMethod => switch (@as(Method, @enumFromInt(index))) {
                .currentStateChanged => {
                    var values = [_]?*anyopaque{null};
                    Object.emit(self.object, 0, &values);
                },
                .qml_requestHome => {
                    self.pending_dashboard = false;
                    self.set(.Home);
                },
                .qml_requestLogin => {
                    self.pending_dashboard = false;
                    self.set(if (self.isLoggedIn()) .Dashboard else .Login);
                },
                .qml_requestDashboard => {
                    const logged_in = self.isLoggedIn();
                    if (!logged_in) self.pending_dashboard = true;
                    self.set(if (logged_in) .Dashboard else .Login);
                },
            },
            else => {},
        }
    }
};
