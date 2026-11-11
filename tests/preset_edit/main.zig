const std = @import("std");
const qt = @import("libqt6zig");
const editor = @import("job_setup/dental/preset_edit.zig");
const allocator = std.heap.c_allocator;
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"preset_edit\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
        _ = write(2, message.ptr, message.len);
        std.process.exit(1);
    };
}

fn equal(actual: qt.QVariant, expected: []const u8) !void {
    const first = qt.QJsonDocument.fromVariant(actual);
    defer first.delete();
    const second = qt.QJsonDocument.fromJson(expected);
    defer second.delete();
    if (second.isNull()) return error.InvalidExpectedDocument;
    const a = first.toJson(allocator);
    defer allocator.free(a);
    const b = second.toJson(allocator);
    defer allocator.free(b);
    if (!std.mem.eql(u8, a, b)) {
        const diagnostic = try std.fmt.allocPrint(allocator, "{{\"event\":\"preset_document_difference\",\"actual\":{s},\"expected\":{s}}}\n", .{ a, b });
        defer allocator.free(diagnostic);
        _ = write(2, diagnostic.ptr, diagnostic.len);
        return error.PresetDocumentMismatch;
    }
}

fn field(value: qt.QVariant, key: []const u8) !qt.QVariant {
    var map = value.toMap(allocator);
    defer {
        for (map.keys()) |name| allocator.free(name);
        for (map.values()) |item| item.delete();
        map.deinit(allocator);
    }
    return qt.QVariant.new3(map.get(key) orelse return error.MissingField);
}

fn verify(init: std.process.Init) !void {
    const args = try qt.init(init.gpa, init.minimal.args);
    defer qt.deinit(init.gpa, args);
    var argc: i32 = @intCast(args.len);
    const app = qt.QCoreApplication.new(init.arena.allocator(), &argc, args);
    defer app.delete();
    if (args.len > 2) return error.InvalidTestArguments;
    const json = qt.QJsonDocument.fromJson(@embedFile("source.json"));
    defer json.delete();
    const source = json.toVariant();
    defer source.delete();
    const global = try field(source, "GlobalSettings");
    defer global.delete();
    const model = try field(source, "ModelSettings");
    defer model.delete();
    const document: editor.Document = .{ .data = source, .global = global, .model = model };
    const id = qt.QUuid.new6("F0243C19-4062-41CB-A730-7B3465237FC5");
    defer id.delete();
    const template = qt.QUuid.new6("7dec6db4-7428-493c-afda-9a1ffa39b447");
    defer template.delete();
    const profile = qt.QUuid.new6("29fa9ba5-6831-4442-b9ba-b5a11abc5542");
    defer profile.delete();
    // Hidden native settings are deliberately nonzero: none may leak into the
    // seven fields this writer edits or overwrite unrelated template fields.
    var supports: std.meta.Child(@FieldType(editor.Edit, "supports")) = undefined;
    @memset(std.mem.asBytes(&supports), 0xa5);
    supports.density = 0.75;
    supports.point = 0.4;
    supports.internal = false;
    supports.bundled = true;
    supports.label = true;
    supports.raft = 1;
    supports.breakaway = false;
    var edit: editor.Edit = .{
        .id = id,
        .template_id = template,
        .name = "模型 λ",
        .material = .{ .builtin = .{ .name = "FLFMGR", .version = 1, .print_setting = "F4_FAST_ARCHES" } },
        .thickness = .{ .mm = 0.16 },
        .bp2 = true,
        .orientation = .{ .enabled = true, .rotation = .{ 0, -90, 0 } },
        .supports = supports,
    };
    const edited = try editor.build(document, edit);
    defer edited.delete();
    try equal(edited, @embedFile("builtin.json"));
    if (args.len == 2) {
        const directory = qt.QDir.new4(args[1]);
        defer directory.delete();
        const path = directory.filePath(allocator, "builtin.json");
        defer allocator.free(path);
        const file = qt.QFile.new2(path);
        defer file.delete();
        if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.WriteOnly)) return error.FixtureOpenFailed;
        const encoded = qt.QJsonDocument.fromVariant(edited);
        defer encoded.delete();
        const bytes = encoded.toJson(allocator);
        defer allocator.free(bytes);
        if (file.write3(bytes) != @as(i64, @intCast(bytes.len)) or !file.flush()) return error.FixtureWriteFailed;
    }
    const edited_global = try field(edited, "GlobalSettings");
    defer edited_global.delete();
    const material = try field(edited_global, "material");
    defer material.delete();
    const kind = try field(material, "type");
    defer kind.delete();
    const version = try field(kind, "version");
    defer version.delete();
    if (version.typeId() != qt.qmetatype_enums.Type.UInt) return error.MaterialVersionTypeChanged;

    edit.material = .{ .profile = profile };
    edit.bp2 = false;
    edit.supports = null;
    edit.orientation = .{ .enabled = false, .rotation = .{ 0, 0, 0 } };
    const custom = try editor.build(document, edit);
    defer custom.delete();
    try equal(custom, @embedFile("custom.json"));
    const custom_global = try field(custom, "GlobalSettings");
    defer custom_global.delete();
    const custom_material = try field(custom_global, "material");
    defer custom_material.delete();
    const custom_uuid = try field(custom_material, "uuid");
    defer custom_uuid.delete();
    if (custom_uuid.typeId() != qt.qmetatype_enums.Type.QUuid) return error.ProfileUuidTypeChanged;

    edit.material = .{ .builtin = .{ .name = "FLFMGR", .version = 1, .print_setting = "F4_FAST_ARCHES" } };
    edit.thickness = .adaptive;
    edit.orientation = .{ .enabled = true, .rotation = .{ 0, @as(f32, 12.3456789), 0 } };
    const adaptive = try editor.build(document, edit);
    defer adaptive.delete();
    try equal(adaptive, @embedFile("adaptive.json"));
    // A later edit must neither mutate the source nor invalidate earlier results.
    try equal(source, @embedFile("source.json"));
    try equal(edited, @embedFile("builtin.json"));

    supports.raft = 99;
    edit.supports = supports;
    if (editor.build(document, edit)) |unexpected| {
        unexpected.delete();
        return error.InvalidRaftAccepted;
    } else |failure| if (failure != error.InvalidPresetRaftType) return failure;
    try equal(source, @embedFile("source.json"));

    // Resolve file references before editing: the saved document must contain the
    // resolved settings rather than retaining links to mutable template files.
    const referenced_json = qt.QJsonDocument.fromJson("{\"GlobalSettings\":\"global.json\",\"ModelSettings\":\"model.json\",\"extension\":true}");
    defer referenced_json.delete();
    const referenced = referenced_json.toVariant();
    defer referenced.delete();
    edit.supports = null;
    const inlined = try editor.build(.{ .data = referenced, .global = global, .model = model }, edit);
    defer inlined.delete();
    const resolved_global = try field(inlined, "GlobalSettings");
    defer resolved_global.delete();
    const resolved_model = try field(inlined, "ModelSettings");
    defer resolved_model.delete();
    if (resolved_global.typeId() != qt.qmetatype_enums.Type.QVariantMap or resolved_model.typeId() != qt.qmetatype_enums.Type.QVariantMap)
        return error.SettingsReferenceNotInlined;
    const reference = try field(referenced, "GlobalSettings");
    defer reference.delete();
    if (reference.typeId() != qt.qmetatype_enums.Type.QString) return error.SettingsReferenceModified;

    if (editor.build(.{ .data = referenced, .global = reference, .model = model }, edit)) |unexpected| {
        unexpected.delete();
        return error.UnresolvedSettingsAccepted;
    } else |failure| if (failure != error.UnresolvedPresetSettings) return failure;

    // Both scalar orientation forms are valid upstream schema inputs. Editing
    // them must replace that representation without losing the rest of the model.
    const scalar_json = qt.QJsonDocument.fromJson("{\"orientation\":\"auto\",\"scale\":2}");
    defer scalar_json.delete();
    const scalar = scalar_json.toVariant();
    defer scalar.delete();
    supports.raft = 2;
    edit.supports = supports;
    edit.orientation = .{ .enabled = false, .rotation = .{ 0, 0, 0 } };
    const scalar_edited = try editor.build(.{ .data = source, .global = global, .model = scalar }, edit);
    defer scalar_edited.delete();
    const scalar_model = try field(scalar_edited, "ModelSettings");
    defer scalar_model.delete();
    try equal(scalar_model,
        \\{"scale":2,"orientation":{"normalize":false,"type":"Arch","tilt_user_deg":[0,0,0]},
        \\"support_settings":{"raft_type":"NONE","raft_label_enabled":true,"breakaway_structure_enabled":false,
        \\"density":0.75,"touchpoint_size_mm":0.4,"internal_supports_enabled":false,"bundled_supports_enabled":true}}
    );
}
