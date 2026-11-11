//! QML object construction and dispatch through libqt6zig's QObject overrides.
const std = @import("std");
const qt = @import("libqt6zig");
const abi = @import("abi.zig");
const Call = qt.qobjectdefs_enums.Call;

pub const QtBaseKind = abi.QtBaseKind;

/// QMetaPropertyBuilder::setRequired is missing from the pinned binding.
pub fn required(property: qt.QMetaPropertyBuilder) void {
    abi.preform_property_required(property);
}

pub const Args = [*]?*anyopaque;

pub fn arg(comptime T: type, args: Args, index: usize) *T {
    return @ptrCast(@alignCast(args[index].?));
}

/// Qt passes null result storage when the caller discards a method's return.
pub fn result(comptime T: type, args: Args) ?*T {
    return if (args[0]) |pointer| @ptrCast(@alignCast(pointer)) else null;
}

/// Replace Qt-constructed value storage, checking its exact declared type.
pub fn store(destination: ?*anyopaque, type_id: i32, value: qt.QVariant) !void {
    const target = destination orelse return;
    if (value.typeId() != type_id) return error.NativeQtResultTypeMismatch;
    qt.QMetaType.destruct(type_id, target);
    if (qt.QMetaType.construct(type_id, target, value.constData()) == null)
        return error.NativeQtResultConstructionFailed;
}

pub fn variant(type_id: i32, data: *const anyopaque) qt.QVariant {
    const meta_type = qt.QMetaType.new4(type_id);
    defer meta_type.delete();
    return qt.QVariant.new44(meta_type, data);
}

/// Invoke an exact Qt contract synchronously, retaining native value types.
/// No implicit conversions are allowed at this boundary.
pub fn invoke(object: qt.QObject, signature: [:0]const u8, inputs: []const qt.QVariant) !qt.QVariant {
    const meta = object.metaObject();
    const index = meta.indexOfMethod(signature);
    if (index < 0) return error.NativeQtMethodUnavailable;
    const method = meta.method(index);
    defer method.delete();
    if (method.parameterCount() != inputs.len) return error.NativeQtArgumentCountMismatch;
    const args = try std.heap.c_allocator.alloc(?*anyopaque, inputs.len + 1);
    defer std.heap.c_allocator.free(args);
    for (inputs, 0..) |input, i| {
        const expected = method.parameterMetaType(@intCast(i));
        defer expected.delete();
        if (expected.id() == qt.qmetatype_enums.Type.QVariant) {
            args[i + 1] = @ptrCast(input.ptr);
        } else {
            if (expected.id() != input.typeId()) return error.NativeQtArgumentTypeMismatch;
            args[i + 1] = input.data();
        }
    }
    const return_type = method.returnMetaType();
    defer return_type.delete();
    if (!return_type.isValid()) return error.NativeQtReturnTypeUnavailable;
    const returned = if (return_type.id() == qt.qmetatype_enums.Type.QVariant or return_type.id() == qt.qmetatype_enums.Type.Void)
        qt.QVariant.new()
    else
        qt.QVariant.new2(return_type);
    errdefer returned.delete();
    args[0] = if (return_type.id() == qt.qmetatype_enums.Type.QVariant) @ptrCast(returned.ptr) else returned.data();
    if (qt.QMetaObject.metacall(object, Call.InvokeMetaMethod, index, &args[0]) >= 0)
        return error.NativeQtMethodNotInvoked;
    return returned;
}

pub fn gadgetProperty(value: qt.QVariant, name: [:0]const u8) !qt.QVariant {
    const meta_type = value.metaType();
    defer meta_type.delete();
    const meta = meta_type.metaObject();
    if (meta.ptr == null) return error.NativeQtGadgetUnavailable;
    const index = meta.indexOfProperty(name);
    if (index < 0) return error.NativeQtPropertyUnavailable;
    const property = meta.property(index);
    defer property.delete();
    return property.readOnGadget(value.constData());
}

/// MaterialProvider exposes const gadget pointers, whereas the plugin manager
/// exposes gadgets by value. Read the pointee through its own Qt metadata.
pub fn pointerGadgetProperty(value: qt.QVariant, name: [:0]const u8) !qt.QVariant {
    const meta_type = value.metaType();
    defer meta_type.delete();
    const meta = meta_type.metaObject();
    if (meta.ptr == null) return error.NativeMaterialGadgetUnavailable;
    const data = value.constData() orelse return error.NativeMaterialGadgetUnavailable;
    const pointer = @as(*const ?*const anyopaque, @ptrCast(@alignCast(data))).* orelse return error.NativeMaterialGadgetUnavailable;
    const index = meta.indexOfProperty(name);
    if (index < 0) return error.NativeMaterialPropertyUnavailable;
    const property = meta.property(index);
    defer property.delete();
    return property.readOnGadget(pointer);
}

pub fn Object(comptime Backend: type) type {
    if (@hasDecl(Backend, "Base") and @offsetOf(Backend, "base") != 0)
        @compileError("Qt inheritance requires the base state as the first field");
    return struct {
        const kind: QtBaseKind = if (@hasDecl(Backend, "qt_base")) Backend.qt_base else if (@hasDecl(Backend, "Base")) Backend.Base.qt_base_kind else .object;
        pub const qt_base_kind = kind;
        comptime {
            if (@hasDecl(Backend, "componentComplete") and kind != .object)
                @compileError("Custom QML completion currently requires a QObject backend");
            if (@hasDecl(Backend, "Base") and kind != Backend.Base.qt_base_kind)
                @compileError("Qt inheritance requires the same concrete Qt base");
        }
        const QtBase = switch (kind) {
            .object => qt.QObject,
            .list_model => qt.QAbstractListModel,
            .painted_item => qt.QQuickPaintedItem,
            .sort_filter_model => qt.QSortFilterProxyModel,
            .item_model => qt.QAbstractItemModel,
        };
        var meta: ?qt.QMetaObject = null;
        var class_name: [:0]const u8 = undefined;
        var method_count: i32 = 0;
        var property_count: i32 = 0;
        var creatable: bool = true;
        var registered_uri: ?[:0]const u8 = null;

        pub fn register(uri: [:0]const u8, name: [:0]const u8) !void {
            try registerType(uri, name, true);
        }

        pub fn registerUncreatable(uri: [:0]const u8, name: [:0]const u8) !void {
            try registerType(uri, name, false);
        }

        fn registerType(uri: [:0]const u8, name: [:0]const u8, allow_creation: bool) !void {
            if (registered_uri) |previous| {
                if (!std.mem.eql(u8, previous, uri) or !std.mem.eql(u8, class_name, name) or creatable != allow_creation)
                    return error.QmlTypeAlreadyRegisteredUseAlias;
                return;
            }
            if (@hasDecl(Backend, "newObject") and allow_creation)
                return error.SpecializedQmlObjectRequiresFactory;
            creatable = allow_creation;
            class_name = name;
            const builder = qt.QMetaObjectBuilder.new();
            defer builder.delete();
            const base = qt.QObject.new();
            defer base.delete();
            builder.setClassName(if (@hasDecl(Backend, "qt_class_name")) Backend.qt_class_name else name);
            const qt_base: ?QtBase = if (kind != .object) QtBase.new() else null;
            defer if (qt_base) |value| value.delete();
            builder.setSuperClass(if (@hasDecl(Backend, "Base")) try Backend.Base.typeMetaObject() else if (qt_base) |value| value.superMetaObject() else if (@hasDecl(Backend, "baseMetaObject")) try Backend.baseMetaObject() else base.metaObject());
            if (@hasDecl(Backend, "qt_empty_base_class_name")) {
                // Some upstream models retain a named base with no local
                // Qt members. It adds identity without another state object.
                const empty_base = qt.QMetaObjectBuilder.new();
                defer empty_base.delete();
                empty_base.setClassName(Backend.qt_empty_base_class_name);
                empty_base.setSuperClass(builder.superClass());
                builder.setSuperClass(empty_base.toMetaObject());
            }
            Backend.describe(builder);
            builder.setStaticMetacallFunction(staticCall);
            method_count = builder.methodCount();
            property_count = builder.propertyCount();
            // Qt registrations retain their metadata until process exit.
            const descriptor = builder.toMetaObject();
            meta = descriptor;
            if (@hasDecl(Backend, "metaObjectReady")) try Backend.metaObjectReady(descriptor);
            if (@hasDecl(Backend, "inherited_notifications")) inline for (Backend.inherited_notifications) |entry| {
                if (!abi.preform_set_inherited_notify(@ptrCast(descriptor.ptr), entry[0], entry[1]))
                    return error.QmlInheritedNotifyRegistrationFailed;
            };
            try registerAlias(uri, name, descriptor);
            registered_uri = uri;
        }

        pub fn alias(uri: [:0]const u8, name: [:0]const u8) !void {
            if (registered_uri == null) return error.QmlTypeAliasBeforeRegistration;
            try registerAlias(uri, name, try typeMetaObject());
        }

        fn registerAlias(uri: [:0]const u8, name: [:0]const u8, descriptor: qt.QMetaObject) !void {
            if (abi.preform_register_zig_type(uri, name, @ptrCast(descriptor.ptr), initialize, if (@hasDecl(Backend, "componentComplete")) componentComplete else null, creatable, kind) < 0)
                return error.QmlTypeRegistrationFailed;
        }

        /// A Zig-derived QObject can retain its registered base's real contract.
        pub fn typeMetaObject() !qt.QMetaObject {
            if (registered_uri == null) return error.QmlTypeNotRegistered;
            return meta orelse error.QmlTypeNotRegistered;
        }

        pub fn inheritedMetacall(object: qt.QObject, call: i32, index: i32, args: *?*anyopaque) i32 {
            return metacall(object, call, index, args);
        }

        pub fn inheritedMetacast(object: qt.QObject, name: [*:0]const u8) ?*anyopaque {
            return metacast(object, name);
        }

        pub fn from(object: qt.QObject) *Backend {
            const value = object.property("_preform_zig_state");
            defer value.delete();
            return @ptrFromInt(value.toULongLong());
        }

        pub fn emit(object: qt.QObject, index: i32, args: []?*anyopaque) void {
            qt.QMetaObject.activate2(object, meta.?, index, &args[0]);
        }

        pub fn create(parent: ?qt.QObject) !qt.QObject {
            if (registered_uri == null) return error.QmlTypeNotRegistered;
            const object = if (kind != .object) qt.QObject{ .ptr = @ptrCast(QtBase.new().ptr) } else if (@hasDecl(Backend, "newObject")) try Backend.newObject() else if (@hasDecl(Backend, "componentComplete")) qt.QObject{ .ptr = @ptrCast(abi.preform_new_parser_object(componentComplete) orelse return error.QmlParserObjectConstructionFailed) } else qt.QObject.new();
            errdefer object.delete();
            if (parent) |owner| object.setParent(owner);
            try install(object);
            return object;
        }

        fn initialize(object: qt.QObject) callconv(.c) void {
            install(object) catch |err| {
                fatal("qml_initialization_failed", err);
            };
        }

        fn componentComplete(object: qt.QObject) callconv(.c) void {
            if (@hasDecl(Backend, "componentComplete")) {
                Backend.componentComplete(from(object)) catch |err| fatal("qml_completion_failed", err);
            }
        }

        fn install(object: qt.QObject) !void {
            const state = try Backend.init(object);
            const value = qt.QVariant.new7(@intFromPtr(state));
            defer value.delete();
            _ = object.setProperty("_preform_zig_state", value);
            // Native abstract interfaces need their own C++ virtual slots.
            // Standard Qt bases use the binding's overrides directly.
            if (kind != .object) {
                const instance = baseObject(object);
                instance.onMetaObject(baseMetaObject);
                instance.onMetacast(baseMetacast);
                instance.onMetacall(baseMetacall);
            } else if (@hasDecl(Backend, "installHooks")) {
                Backend.installHooks(object, metaObject, metacast, metacall);
            } else {
                object.onMetaObject(metaObject);
                object.onMetacast(metacast);
                object.onMetacall(metacall);
            }
            if (kind != .object) baseObject(object).onDestroyed(baseDestroyed) else object.onDestroyed(destroyed);
            if (@hasDecl(Backend, "ready")) {
                try state.ready();
            }
        }

        fn metaObject(_: qt.QObject) callconv(.c) qt.QMetaObject {
            return meta.?;
        }

        fn metacast(object: qt.QObject, name: [*:0]const u8) callconv(.c) ?*anyopaque {
            if (std.mem.eql(u8, std.mem.span(name), class_name)) return @ptrCast(object.ptr);
            if (@hasDecl(Backend, "qt_class_name"))
                if (std.mem.eql(u8, std.mem.span(name), Backend.qt_class_name)) return @ptrCast(object.ptr);
            if (@hasDecl(Backend, "qt_empty_base_class_name"))
                if (std.mem.eql(u8, std.mem.span(name), Backend.qt_empty_base_class_name)) return @ptrCast(object.ptr);
            return if (@hasDecl(Backend, "Base")) Backend.Base.inheritedMetacast(object, name) else if (kind != .object) baseObject(object).superMetacast(std.mem.span(name)) else if (@hasDecl(Backend, "baseMetacast")) Backend.baseMetacast(object, name) else object.superMetacast(std.mem.span(name));
        }

        fn metacall(object: qt.QObject, call: i32, index: i32, args: *?*anyopaque) callconv(.c) i32 {
            const local = if (@hasDecl(Backend, "Base")) Backend.Base.inheritedMetacall(object, call, index, args) else if (kind != .object) baseObject(object).superMetacall(call, index, args) else if (@hasDecl(Backend, "baseMetacall")) Backend.baseMetacall(object, call, index, args) else object.superMetacall(call, index, args);
            if (local < 0) return local;
            const count = switch (call) {
                Call.InvokeMetaMethod, Call.RegisterMethodArgumentMetaType => method_count,
                Call.ReadProperty, Call.WriteProperty, Call.ResetProperty, Call.RegisterPropertyMetaType, Call.BindableProperty => property_count,
                else => return local,
            };
            if (local < count) staticCall(object, call, local, args);
            return local - count;
        }

        fn staticCall(object: qt.QObject, call: i32, index: i32, raw: *?*anyopaque) callconv(.c) void {
            const args: Args = @ptrCast(raw);
            if (call == Call.RegisterMethodArgumentMetaType) {
                const method = meta.?.method(meta.?.methodOffset() + index);
                defer method.delete();
                const type_value = method.parameterMetaType(arg(i32, args, 1).*);
                defer type_value.delete();
                const destination = qt.QMetaType{ .ptr = @ptrCast(args[0].?) };
                destination.copyAssign(type_value);
                return;
            }
            if (call == Call.RegisterPropertyMetaType) {
                const property = meta.?.property(meta.?.propertyOffset() + index);
                defer property.delete();
                const type_value = property.metaType();
                defer type_value.delete();
                const destination = qt.QMetaType{ .ptr = @ptrCast(args[0].?) };
                destination.copyAssign(type_value);
                return;
            }
            // Dispatch errors signal a broken internal/SDK contract. Expected
            // user failures belong in the backend's explicit QML error state.
            Backend.dispatch(from(object), call, index, args) catch |err| {
                fatal("qml_dispatch_failed", err);
            };
        }

        fn fatal(comptime event: []const u8, failure: anyerror) noreturn {
            std.debug.print("{{\"event\":\"{s}\",\"class\":\"{s}\",\"code\":\"{s}\"}}\n", .{ event, class_name, @errorName(failure) });
            // QCoreApplication::exit only schedules event-loop termination;
            // Qt can otherwise continue writing properties on a failed object.
            std.process.exit(1);
        }

        fn destroyed(object: qt.QObject) callconv(.c) void {
            from(object).deinit();
        }

        fn baseObject(object: qt.QObject) QtBase {
            return .{ .ptr = @ptrCast(object.ptr) };
        }
        fn baseMetaObject(value: QtBase) callconv(.c) qt.QMetaObject {
            return metaObject(.{ .ptr = @ptrCast(value.ptr) });
        }
        fn baseMetacast(value: QtBase, name: [*:0]const u8) callconv(.c) ?*anyopaque {
            return metacast(.{ .ptr = @ptrCast(value.ptr) }, name);
        }
        fn baseMetacall(value: QtBase, call: i32, index: i32, args: *?*anyopaque) callconv(.c) i32 {
            return metacall(.{ .ptr = @ptrCast(value.ptr) }, call, index, args);
        }
        fn baseDestroyed(value: QtBase) callconv(.c) void {
            destroyed(.{ .ptr = @ptrCast(value.ptr) });
        }
    };
}
