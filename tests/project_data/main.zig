const std = @import("std");
const qt = @import("libqt6zig");
const rows = @import("project/data.zig");
const Vendor = @import("native/vendor.zig").Vendor;
const registry = @import("server_registry");
extern "c" fn write(c_int, [*]const u8, usize) isize;
extern fn preform_test_project_data_contract(qt.QObject, qt.QUrl) callconv(.c) c_int;

pub const std_options: std.Options = .{ .logFn = log };
fn log(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"project_data\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

fn argument(args: []const [:0]const u8, name: []const u8) ![:0]const u8 {
    for (args, 0..) |item, index| {
        if (std.mem.eql(u8, item, name) and index + 1 < args.len) return args[index + 1];
    }
    return error.MissingProjectDataArgument;
}
fn assignJson(object: qt.QObject, text: []const u8) !void {
    const document = qt.QJsonDocument.fromJson(text);
    defer document.delete();
    const fields = document.toVariant();
    defer fields.delete();
    try rows.assign(object, fields);
}
fn integer(object: qt.QObject, name: [:0]const u8) i32 {
    const value = object.property(name);
    defer value.delete();
    return value.toInt();
}
fn yes(object: qt.QObject, name: [:0]const u8) bool {
    const value = object.property(name);
    defer value.delete();
    return value.toBool();
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    // The pinned SDK supplies Core enum metadata without starting services.
    var vendor = try Vendor.open(init, try argument(args, "--vendor-library"));
    defer vendor.deinit();
    var core: qt.QMetaObject = .{ .ptr = null };
    inline for (registry.namespaces) |namespace| {
        if (comptime std.mem.eql(u8, namespace.name, "ModelLocking")) {
            core = .{ .ptr = @ptrCast(@constCast(vendor.library.pointer(*const anyopaque, namespace.meta_object))) };
        }
    }
    if (core.ptr == null) return error.NativeCoreMetadataUnavailable;
    const locking = core.enumerator(core.indexOfEnumerator("ModelLocking"));
    defer locking.delete();
    const native_locking = locking.metaType();
    defer native_locking.delete();
    _ = native_locking.id();
    try rows.register(core);
    try rows.register(core);

    var owner: ?qt.QObject = qt.QObject.new();
    defer if (owner) |object| object.delete();
    const engine = qt.QQmlEngine.new();
    defer engine.delete();
    const objects = [_]qt.QObject{
        try rows.create(.volume, owner), try rows.create(.item, owner), try rows.create(.edit, owner),
    };
    const kinds = [_]rows.Kind{ .volume, .item, .edit };
    inline for (0..3) |index| {
        const object = objects[index];
        const meta = object.metaObject();
        if (!std.mem.eql(u8, meta.className(), kinds[index].className()) or
            !std.mem.eql(u8, meta.superClass().className(), "QObject") or
            meta.methodCount() != meta.methodOffset()) return error.ProjectDataClassMismatch;
        if (index == 0) {
            if (meta.enumeratorCount() != meta.enumeratorOffset()) return error.ProjectDataEnumMismatch;
        } else {
            if (meta.enumeratorCount() != meta.enumeratorOffset() + 1) return error.ProjectDataEnumMismatch;
            const enumeration = meta.enumerator(meta.enumeratorOffset());
            defer enumeration.delete();
            if (!enumeration.isScoped() or enumeration.isFlag() or enumeration.keyCount() != 4) return error.ProjectDataEnumMismatch;
            inline for (if (index == 1) .{ "Part", "Group", "Cage", "Frame" } else .{ "Label", "Hole", "Hollow", "Texture" }, 0..) |name, value_index| {
                if (!std.mem.eql(u8, enumeration.key(@intCast(value_index)), name) or enumeration.value(@intCast(value_index)) != value_index) return error.ProjectDataEnumMismatch;
            }
        }
        for (@as(usize, @intCast(meta.propertyOffset()))..@as(usize, @intCast(meta.propertyCount()))) |p| {
            const property = meta.property(@intCast(p));
            defer property.delete();
            if (!property.isReadable() or property.isWritable() or property.hasNotifySignal() or
                property.isConstant() or !property.isBindable()) return error.ProjectDataPropertyMismatch;
            const bindable = property.bindable(object);
            defer bindable.delete();
            const type_id = property.metaType();
            defer type_id.delete();
            const bound_type = bindable.metaType();
            defer bound_type.delete();
            if (!bindable.isValid() or type_id.id() != bound_type.id()) return error.ProjectDataBindingTypeMismatch;
        }
        const path = try std.fmt.allocPrint(init.arena.allocator(), "{s}/{s}.json", .{ try argument(args, "--output-root"), @tagName(kinds[index]) });
        const url = qt.QUrl.fromLocalFile(path);
        defer url.delete();
        if (preform_test_project_data_contract(object, url) != 1) return error.ProjectDataContractWriteFailed;
        const value = try rows.value(object);
        defer value.delete();
        if (!std.mem.eql(u8, value.typeName(), (comptime kinds[index].className()) ++ "*")) return error.ProjectDataPointerTypeMismatch;
        qt.QJSEngine.setObjectOwnership(object, qt.qjsengine_enums.ObjectOwnership.CppOwnership);
        engine.rootContext().setContextProperty2(.{ "volumeContext", "itemContext", "editContext" }[index], value);
    }
    const lock_property = objects[1].metaObject().property(objects[1].metaObject().indexOfProperty("locking"));
    defer lock_property.delete();
    const lock_type = lock_property.metaType();
    defer lock_type.delete();
    if (lock_type.id() != native_locking.id() or lock_type.flags() != native_locking.flags() or
        lock_type.metaObject().ptr != native_locking.metaObject().ptr) return error.NativeLockingTypeMismatch;

    try assignJson(objects[0],
        \\{"name":"Volume λ","printerFamilyName":"Form 4","printerModelName":"Form 4B","materialName":"Black","materialCode":"FLGPBK05","numberOfParts":3,"numberOfVisibleParts":2,"active":true}
    );
    try assignJson(objects[1],
        \\{"name":"Part λ","type":2,"selected":true,"hidden":false,"active":true,"locking":3,"modelId":"{11111111-2222-3333-4444-555555555555}","subTreeModelIds":["one","two"],"numChildren":2,"outOfBuildVolume":false,"hasEdits":true}
    );
    try assignJson(objects[2],
        \\{"editId":"{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}","kind":3,"text":"Texture λ","modelId":"{11111111-2222-3333-4444-555555555555}","active":true,"hidden":false,"isLast":true}
    );
    const component = qt.QQmlComponent.new2(engine);
    defer component.delete();
    const location = qt.QUrl.new3("qrc:/tests/project_data/main.qml");
    defer location.delete();
    component.setData(@embedFile("main.qml"), location);
    if (!component.isReady()) return error.ProjectDataComponentNotReady;
    const view = component.create(engine.rootContext());
    if (view.ptr == null) return error.ProjectDataViewCreationFailed;
    defer view.delete();
    if (!yes(view, "valuesValid")) return error.ProjectDataInitialQmlValues;
    const count = integer(view, "volumeChanges");
    try assignJson(objects[0], "{\"name\":\"Renamed λ\",\"numberOfParts\":5,\"active\":false}");
    if (integer(view, "volumeChanges") != count + 1) return error.ProjectDataNonAtomicUpdate;
    try assignJson(objects[0], "{\"name\":\"Renamed λ\",\"numberOfParts\":5,\"active\":false}");
    if (integer(view, "volumeChanges") != count + 1) return error.ProjectDataNoOpNotification;
    if (assignJson(objects[0], "{\"name\":\"Invalid\",\"unknown\":true}")) |_| {
        return error.InvalidProjectDataAccepted;
    } else |failure| if (failure != error.InvalidProjectDataUpdate) return failure;
    if (integer(view, "volumeChanges") != count + 1) return error.ProjectDataInvalidUpdateMutatedRow;
    try assignJson(objects[1], "{\"hidden\":true}");
    try assignJson(objects[2], "{\"text\":\"Edited λ\"}");
    inline for (objects, .{ "volumeContext", "itemContext", "editContext" }) |object, name| {
        const value = try rows.value(object);
        defer value.delete();
        const meta = value.metaType();
        defer meta.delete();
        const empty = qt.QVariant.new2(meta);
        defer empty.delete();
        engine.rootContext().setContextProperty2(name, empty);
    }
    engine.collectGarbage();
    if (!yes(view, "retainedValid")) return error.ProjectDataPrematureCollection;
    owner.?.delete();
    owner = null;
    if (!yes(view, "destroyed")) return error.ProjectDataDanglingQmlReferences;
}
