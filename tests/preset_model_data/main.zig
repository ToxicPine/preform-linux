const std = @import("std");
const qt = @import("libqt6zig");
const models = @import("presets/model_data.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"preset_model_data\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    const engine = qt.QQmlEngine.new();
    defer engine.delete();
    {
        const original = try models.create();
        defer original.delete();
        const meta = original.metaType();
        defer meta.delete();
        if (meta.sizeOf2() != 56 or (meta.flags() & qt.qmetatype_enums.TypeFlag.IsGadget) == 0 or
            !std.mem.eql(u8, original.typeName(), models.name)) return error.ModelDataTypeMismatch;
        const object = meta.metaObject();
        if (object.propertyCount() != 4 or object.methodCount() != 0) return error.ModelDataContractMismatch;
        // Core::ModelId is the original property's spelling of Qt's QUuid alias.
        const model_id = qt.QMetaType.fromName("Core::ModelId");
        defer model_id.delete();
        if (model_id.id() != qt.qmetatype_enums.Type.QUuid) return error.ModelIdAliasMismatch;
        inline for (.{ "isLoaded", "modelId", "path", "displayName" }, .{ "bool", "QUuid", "QUrl", "QString" }) |field_name, type_name| {
            const field = object.property(object.indexOfProperty(field_name));
            defer field.delete();
            if (!field.isReadable() or !field.isWritable() or field.hasNotifySignal() or
                !std.mem.eql(u8, field.typeName(), type_name))
            {
                var buffer: [256]u8 = undefined;
                const message = try std.fmt.bufPrint(&buffer, "{{\"event\":\"property_mismatch\",\"field\":\"{s}\",\"actual_type\":\"{s}\",\"expected_type\":\"{s}\"}}\n", .{ field_name, field.typeName(), type_name });
                _ = write(2, message.ptr, message.len);
                return error.ModelDataPropertyMismatch;
            }
        }
        const loaded = try models.read(original, "isLoaded");
        defer loaded.delete();
        const identity = try models.read(original, "modelId");
        defer identity.delete();
        const uuid = identity.toUuid();
        defer uuid.delete();
        if (loaded.toBool() or !uuid.isNull()) return error.ModelDataDefaultMismatch;
        const multi = qt.QUrl.fromLocalFile("/tmp/arch.scan.stl");
        defer multi.delete();
        const queued = try models.queued(multi);
        defer queued.delete();
        const caption = try models.read(queued, "displayName");
        defer caption.delete();
        const caption_text = caption.toString(init.gpa);
        defer init.gpa.free(caption_text);
        if (!std.mem.eql(u8, caption_text, "arch.scan")) return error.ModelDataCaptionMismatch;
        const url = qt.QUrl.fromLocalFile("/tmp/queued-model-λ.stl");
        defer url.delete();
        const path = qt.QVariant.new26(url);
        defer path.delete();
        try models.write(original, "path", path);
        const title = qt.QVariant.new24("queued-model-λ.stl");
        defer title.delete();
        try models.write(original, "displayName", title);
        const model_uuid = qt.QUuid.createUuid();
        defer model_uuid.delete();
        const model_identity = qt.QVariant.new29(model_uuid);
        defer model_identity.delete();
        try models.write(original, "modelId", model_identity);
        const stored_identity = try models.read(original, "modelId");
        defer stored_identity.delete();
        const identity_meta = model_identity.metaType();
        defer identity_meta.delete();
        if (!identity_meta.equals(stored_identity.constData(), model_identity.constData())) return error.ModelDataUuidWriteFailed;
        const snapshot = qt.QVariant.new3(original);
        defer snapshot.delete();
        const sequence = try models.list(&.{original});
        defer sequence.delete();
        if (!std.mem.eql(u8, sequence.typeName(), models.list_name)) return error.ModelDataListTypeMismatch;
        const values = sequence.toList(init.gpa);
        defer init.gpa.free(values);
        defer for (values) |value| value.delete();
        if (values.len != 1 or values[0].typeId() != original.typeId()) return error.ModelDataListConversionFailed;
        const yes = qt.QVariant.new8(true);
        defer yes.delete();
        try models.write(original, "isLoaded", yes);
        const copied_loaded = try models.read(snapshot, "isLoaded");
        defer copied_loaded.delete();
        const listed_loaded = try models.read(values[0], "isLoaded");
        defer listed_loaded.delete();
        if (copied_loaded.toBool() or listed_loaded.toBool()) return error.ModelDataSnapshotMutated;
        if (models.list(&.{title})) |invalid| {
            invalid.delete();
            return error.ForeignModelAccepted;
        } else |failure| if (failure != error.ExpectedPresetModelSequence) return failure;
        engine.rootContext().setContextProperty2("models", sequence);
    }
    const component = qt.QQmlComponent.new2(engine);
    defer component.delete();
    const location = qt.QUrl.new3("qrc:/tests/preset_model_data/main.qml");
    defer location.delete();
    component.setData(@embedFile("main.qml"), location);
    if (!component.isReady()) return error.ModelDataQmlNotReady;
    const object = component.create(engine.rootContext());
    if (object.ptr == null) return error.ModelDataQmlCreationFailed;
    defer object.delete();
    const valid = object.property("valid");
    defer valid.delete();
    if (!valid.toBool()) return error.ModelDataQmlMismatch;
    const empty = try models.list(&.{});
    defer empty.delete();
    engine.rootContext().setContextProperty2("models", empty);
    engine.collectGarbage();
    const survived = object.property("survived");
    defer survived.delete();
    if (!survived.toBool()) return error.ModelDataQmlLifetimeFailed;
}
