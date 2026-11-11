const std = @import("std");
const qt = @import("libqt6zig");
const tabs = @import("print_settings/editor/source_tab.zig");
extern "c" fn write(c_int, [*]const u8, usize) isize;

pub fn main(init: std.process.Init) void {
    verify(init) catch |failure| {
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "{{\"event\":\"test_failure\",\"case\":\"editor_source_tabs\",\"code\":\"{s}\"}}\n", .{@errorName(failure)}) catch unreachable;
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
        const own = try tabs.builtin(.custom);
        defer own.delete();
        const meta = own.metaType();
        defer meta.delete();
        if ((meta.flags() & qt.qmetatype_enums.TypeFlag.IsGadget) == 0 or
            !std.mem.eql(u8, own.typeName(), "PreForm::PrintSettings::Editor::PrintSettingsSourceTab"))
            return error.SourceTabValueTypeMismatch;
        const upstream = try tabs.builtin(.formlabs);
        defer upstream.delete();
        const folder = try tabs.configurable("/tmp/editor-source-tabs-λ");
        defer folder.delete();
        const equivalent = try tabs.configurable("/tmp/./editor-source-tabs-λ");
        defer equivalent.delete();
        const different = try tabs.configurable("/var/tmp/editor-source-tabs-λ");
        defer different.delete();
        const filtered = qt.QDir.new4("/tmp/editor-source-tabs-λ");
        defer filtered.delete();
        filtered.setNameFilters(init.gpa, &.{"*.fps"});
        const filtered_tab = try tabs.fromDirectory(filtered);
        defer filtered_tab.delete();
        const builtin_path = try tabs.directory(own);
        defer builtin_path.delete();
        if (builtin_path.isValid()) return error.BuiltinHasDirectory;
        const path = try tabs.directory(equivalent);
        defer path.delete();
        const url = path.toUrl();
        defer url.delete();
        const local = url.toLocalFile(init.arena.allocator());
        if (!std.mem.eql(u8, local, "/tmp/editor-source-tabs-λ")) return error.DirectoryNotNormalized;
        const foreign = qt.QVariant.new24("foreign");
        defer foreign.delete();
        const copied = try tabs.fromVariant(own);
        defer copied.delete();
        if (copied.typeId() != own.typeId() or !meta.equals(own.constData(), copied.constData()))
            return error.SourceTabConversionChangedValue;
        const fallback = try tabs.fromVariant(foreign);
        defer fallback.delete();
        inline for (.{ "title", "loggingName", "source", "isConfigurableSourceDir" }) |name| {
            const field = meta.metaObject().property(meta.metaObject().indexOfProperty(name));
            defer field.delete();
            const value = field.readOnGadget(fallback.constData());
            defer value.delete();
            if (comptime std.mem.eql(u8, name, "source") or std.mem.eql(u8, name, "isConfigurableSourceDir")) {
                if (value.toInt() != 0) return error.SourceTabDefaultValueMismatch;
            } else {
                const text = value.toString(init.gpa);
                defer init.gpa.free(text);
                if (text.len != 0) return error.SourceTabDefaultCaptionMismatch;
            }
        }
        if (tabs.directory(foreign)) |value| {
            value.delete();
            return error.ForeignSourceTabAccepted;
        } else |failure| if (failure != error.ExpectedEditorSourceTab) return failure;

        var values = [_]qt.QVariant{ own, upstream, folder, equivalent, different, filtered_tab };
        const list = qt.QVariant.new20(&values);
        engine.rootContext().setContextProperty2("tabs", list);
        list.delete();
    }
    const component = qt.QQmlComponent.new2(engine);
    defer component.delete();
    const location = qt.QUrl.new3("qrc:/tests/editor_source_tabs/main.qml");
    defer location.delete();
    component.setData(@embedFile("main.qml"), location);
    if (!component.isReady()) return error.SourceTabQmlNotReady;
    const object = component.create(engine.rootContext());
    if (object.ptr == null) return error.SourceTabQmlCreationFailed;
    defer object.delete();
    inline for (.{ "initialValues", "valueEquality", "immutable", "copiedValueSurvives" }) |property| {
        const result = object.property(property);
        defer result.delete();
        if (!result.toBool()) return error.SourceTabQmlContractFailed;
    }
    const empty = qt.QVariant.new20(&.{});
    defer empty.delete();
    engine.rootContext().setContextProperty2("tabs", empty);
    engine.collectGarbage();
    const survived = object.property("copiedValueSurvives");
    defer survived.delete();
    if (!survived.toBool()) return error.SourceTabValueLifetimeFailed;
}
