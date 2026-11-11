//! Reuse audited native QML types from the exact upstream Linux server build.
const std = @import("std");
const qt = @import("libqt6zig");
const abi = @import("../qt/abi.zig");
const registry = @import("server_registry");
const builtin = @import("builtin");
const native = @import("abi.zig");

extern fn qVersion() callconv(.c) [*:0]const u8;
extern "c" fn dlopen([*:0]const u8, c_int) ?*anyopaque;
extern "c" fn dlerror() ?[*:0]const u8;
extern "c" fn dlinfo(*anyopaque, c_int, *?*LinkMap) c_int;
const LinkMap = extern struct {
    address: usize,
    name: ?[*:0]const u8,
    dynamic: ?*anyopaque,
    next: ?*LinkMap,
    previous: ?*LinkMap,
};
const SharedPtr = @import("shared.zig").Shared;
const rtld_now = 2;
const rtld_di_linkmap = 2;

pub const Vendor = struct {
    library: native.Library,
    plugin_manager: SharedPtr = .{},
    // Qt retains metatype descriptors and native function addresses until process exit.
    // Deliberately keep the library loaded and descriptors alive for the same lifetime:
    // its static initializers have already run, so no failure path closes it either.
    pub fn open(init: std.process.Init, path: []const u8) !Vendor {
        if (!std.mem.eql(u8, std.mem.span(qVersion()), "6.11.1")) return error.QtVersionMismatch;
        if (builtin.cpu.arch != .x86_64) return error.UpstreamNativeTypesRequireX86_64;
        try @import("tls.zig").verifyReservation();
        const data = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(512 * 1024 * 1024));
        defer init.gpa.free(data);
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &hash, .{});
        var expected_bytes: [32]u8 = undefined;
        const expected = try std.fmt.hexToBytes(&expected_bytes, registry.library_sha256);
        if (!std.mem.eql(u8, &hash, expected)) return error.UpstreamLibraryHashMismatch;
        const sentinel = try init.arena.allocator().dupeZ(u8, path);
        const handle = dlopen(sentinel, rtld_now) orelse {
            if (dlerror()) |message| std.log.err("Native library: {s}", .{message});
            return error.NativeLibraryLoadFailed;
        };
        var map: ?*LinkMap = null;
        if (dlinfo(handle, rtld_di_linkmap, &map) != 0 or map == null) return error.NativeLibraryMapFailed;
        return .{ .library = .{ .base = map.?.address } };
    }

    pub fn registerTypes(self: *Vendor) !void {
        const library = self.library;
        library.function(.initialize_application)();
        library.function(.initialize_fonts)();
        for (registry.initializers) |initializer| {
            library.pointer(native.Initializer, initializer.offset)();
            std.log.debug("Registered upstream module {s}", .{initializer.name});
        }
        const manager = &self.plugin_manager;
        library.function(.create_plugin_manager)(manager);
        if (manager.object == null or manager.control == null) return error.PluginManagerCreationFailed;
        library.function(.register_plugin_manager)(manager.object.?);
        if (abi.preform_register_native_singleton("PreFormPluginManager", "Manager", manager.object.?, null) < 0)
            return error.PluginManagerRegistrationFailed;
        std.log.debug("Registered original plugin manager", .{});
        for (registry.singletons) |item| {
            const instance = library.pointer(native.SingletonGetter, item.getter);
            if (abi.preform_register_native_singleton(item.uri.ptr, item.name.ptr, instance(), null) < 0)
                return error.NativeSingletonRegistrationFailed;
        }
        for (registry.namespaces) |item| {
            if (qt.qqml_h.qmlTypeId(item.uri, 1, 0, item.name) >= 0) continue;
            const meta = qt.QMetaObject{ .ptr = @ptrCast(@constCast(library.pointer(*const anyopaque, item.meta_object))) };
            if (qt.qqml_h.qmlRegisterUncreatableMetaObject(meta, item.uri, 1, 0, item.name, "This type provides native enum values") < 0)
                return error.NativeNamespaceRegistrationFailed;
        }
        for (registry.desktop_enums) |item| {
            if (qt.qqml_h.qmlTypeId(item.uri, 1, 0, item.name) >= 0) continue;
            const builder = qt.QMetaObjectBuilder.new();
            defer builder.delete();
            builder.setClassName(item.class_name);
            for (item.enums) |table| {
                const enumeration = builder.addEnumerator(table.name);
                defer enumeration.delete();
                enumeration.setIsScoped(table.scoped);
                enumeration.setIsFlag(table.flag);
                for (table.keys) |key| _ = enumeration.addKey(key.name, key.value);
            }
            // QML retains this metadata for the process lifetime.
            const meta = builder.toMetaObject();
            if (qt.qqml_h.qmlRegisterUncreatableMetaObject(meta, item.uri, 1, 0, item.name, "This type provides desktop enum values") < 0)
                return error.DesktopEnumRegistrationFailed;
        }
        for (registry.types) |item| {
            if (qt.qqml_h.qmlTypeId(item.uri, 1, 0, item.name) >= 0) continue;
            const id = abi.preform_register_native_type(
                item.uri.ptr,
                item.name.ptr,
                library.pointer(*const anyopaque, item.meta_object),
                if (item.meta_type != 0) library.pointer(*const anyopaque, item.meta_type) else null,
                if (item.pointer_meta_type != 0) library.pointer(*const anyopaque, item.pointer_meta_type) else null,
            );
            if (id < 0) return error.NativeTypeRegistrationFailed;
            // Dynamic desktop methods resolve enum names through QMetaType.
            // QML registration alone leaves these SDK descriptors lazy.
            const meta = qt.QMetaObject{ .ptr = @ptrCast(@constCast(library.pointer(*const anyopaque, item.meta_object))) };
            var index = meta.enumeratorOffset();
            while (index < meta.enumeratorCount()) : (index += 1) {
                const enumeration = meta.enumerator(index);
                defer enumeration.delete();
                const enum_type = enumeration.metaType();
                defer enum_type.delete();
                if (enum_type.isValid() and enum_type.id() <= 0) return error.NativeEnumTypeRegistrationFailed;
            }
            std.log.debug("Registered original type {s}.{s}: {d}", .{ item.uri, item.name, id });
        }
    }

    pub fn deinit(self: *Vendor) void {
        self.plugin_manager.release(self.library);
    }
};
