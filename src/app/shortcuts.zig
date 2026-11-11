//! Original shortcut labels with Qt's native Linux key bindings and spelling.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const abi = @import("../qt/abi.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Translator);
const Method = enum(i32) { nativeText, nativeKeyTokens, printableKey };
const labels = .{
    .{ "Ctrl", "keyboard modifier" },
    .{ "Shift", "keyboard modifier" },
    .{ "Alt", "keyboard modifier" },
    .{ "Meta", "keyboard modifier" },
    .{ "Up", "up arrow key" },
    .{ "Right", "right arrow key" },
    .{ "Left", "left arrow key" },
    .{ "Down", "down arrow key" },
};

pub fn createSingleton() !qt.QObject {
    try Object.registerUncreatable("LibPreForm.Native", "ShortcutTranslator");
    const object = try Object.create(null);
    errdefer object.delete();
    if (abi.preform_register_native_singleton("UI.Base", "ShortcutTranslator", @ptrCast(object.ptr), null) < 0)
        return error.ShortcutTranslatorRegistrationFailed;
    return object;
}

fn nativeText(input: qt.QVariant) []const u8 {
    if (input.isNull()) return "";
    const sequence = switch (input.typeId()) {
        qt.qmetatype_enums.Type.Int => blk: {
            const key = input.toInt();
            // The desktop accepts StandardKey values 1..70, never raw Qt keys.
            if (key < 1 or key > 70) return "";
            break :blk qt.QKeySequence.new6(key);
        },
        qt.qmetatype_enums.Type.QString => blk: {
            const text = input.toString(allocator);
            defer allocator.free(text);
            break :blk qt.QKeySequence.new7(text, qt.qkeysequence_enums.SequenceFormat.NativeText);
        },
        else => return "",
    };
    defer sequence.delete();
    return sequence.toString1(allocator, qt.qkeysequence_enums.SequenceFormat.NativeText);
}

fn tokens(text: []const u8) !qt.QVariant {
    var result: std.ArrayList([]const u8) = .empty;
    defer result.deinit(allocator);
    if (std.mem.indexOfScalar(u8, text, '+') != null) {
        var parts = std.mem.splitScalar(u8, text, '+');
        while (parts.next()) |part| if (part.len != 0) try result.append(allocator, part);
        // Splitting must retain a literal plus key, including Ctrl++.
        if (std.mem.eql(u8, text, "+") or std.mem.endsWith(u8, text, "++"))
            try result.append(allocator, "+");
    } else {
        var characters = std.unicode.Utf8View.initUnchecked(text).iterator();
        var offset: usize = 0;
        while (characters.nextCodepointSlice()) |character| {
            if (std.mem.indexOf(u8, "⌘⌥⌃⇧⇪", character) == null) break;
            try result.append(allocator, character);
            offset += character.len;
        }
        if (offset < text.len) try result.append(allocator, text[offset..]);
    }
    return qt.QVariant.new25(allocator, result.items);
}

const Translator = struct {
    pub const qt_class_name = "PreForm::ShortcutTranslator";
    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        _ = builder.addClassInfo("QML.Element", "auto");
        _ = builder.addClassInfo("QML.Singleton", "true");
        inline for (std.enums.values(Method)) |method_name| {
            const printable = method_name == .printableKey;
            const method = builder.addMethod2(@tagName(method_name) ++ (if (printable) "(QString)" else "(QVariant)"), if (method_name == .nativeKeyTokens) "QStringList" else "QString");
            method.setConst();
            method.setParameterNames(allocator, &.{if (printable) "keyString" else "shortcut"});
            method.delete();
        }
    }
    pub fn init(_: qt.QObject) !*Translator {
        return allocator.create(Translator);
    }
    pub fn deinit(self: *Translator) void {
        allocator.destroy(self);
    }
    pub fn dispatch(_: *Translator, call: i32, index: i32, args: qml.Args) !void {
        if (call != qt.qobjectdefs_enums.Call.InvokeMetaMethod) return;
        const method: Method = @enumFromInt(index);
        const input = if (method == .printableKey)
            qml.variant(qt.qmetatype_enums.Type.QString, args[1].?)
        else
            qt.QVariant.new3(qt.QVariant{ .ptr = @ptrCast(args[1].?) });
        defer input.delete();
        const text = if (method == .printableKey) input.toString(allocator) else nativeText(input);
        defer allocator.free(text);
        const result = switch (method) {
            .nativeText => qt.QVariant.new24(text),
            .nativeKeyTokens => try tokens(text),
            .printableKey => blk: {
                inline for (labels) |label| {
                    if (std.mem.eql(u8, text, label[0])) {
                        const translated = qt.QCoreApplication.translate3(allocator, "CoreKeyboardShortcuts", label[0], label[1]);
                        defer allocator.free(translated);
                        break :blk qt.QVariant.new24(translated);
                    }
                }
                break :blk qt.QVariant.new24(text);
            },
        };
        defer result.delete();
        try qml.store(args[0], if (method == .nativeKeyTokens) qt.qmetatype_enums.Type.QStringList else qt.qmetatype_enums.Type.QString, result);
    }
};
