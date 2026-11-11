//! Original SVG-backed painted item, using the pinned desktop's geometry.
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const native_context = @import("../native/context.zig");
const allocator = std.heap.c_allocator;
const Object = qml.Object(Droplet);
const Method = enum(i32) { materialCodeChanged, colorChanged, qml_getMaterialIconColor, renderFailed };
const Field = enum(i32) { materialCode, color };
const unknown = ":/lib/UI/icons/resin_droplets/Unknown.svg";
// Qt registrations and the original inline template live until process exit.
var svg_template: []const u8 = &.{};

pub fn register() !void {
    if (svg_template.len == 0) {
        const file = qt.QFile.new2(":/metadata/resin-droplet.svg");
        defer file.delete();
        if (!file.open(qt.qiodevicebase_enums.OpenModeFlag.ReadOnly)) return error.DropletTemplateUnavailable;
        const bytes = file.readAll(allocator);
        errdefer allocator.free(bytes);
        if (std.mem.count(u8, bytes, "%1") != 1) return error.DropletTemplateInvalid;
        svg_template = bytes;
    }
    try Object.register("UI", "ResinDroplet");
}

const Droplet = struct {
    pub const qt_base: qml.QtBaseKind = .painted_item;
    object: qt.QObject,
    values: [2]qt.QVariant,

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        inline for (std.enums.values(Method)) |method| {
            const entry = switch (method) {
                .materialCodeChanged, .colorChanged => builder.addSignal(@tagName(method) ++ "()"),
                .qml_getMaterialIconColor => builder.addMethod2("qml_getMaterialIconColor(const knobs::Material_Scene*)", "QString"),
                .renderFailed => builder.addSlot("renderFailed()"),
            };
            if (method == .renderFailed) entry.setAccess(qt.qmetaobject_enums.Access.Private);
            entry.delete();
        }
        inline for (std.enums.values(Field)) |field| {
            const property = builder.addProperty32(@tagName(field), "QString", @intFromEnum(field));
            property.setReadable(true);
            property.setWritable(true);
            property.delete();
        }
    }
    pub fn init(object: qt.QObject) !*Droplet {
        const self = try allocator.create(Droplet);
        self.* = .{ .object = object, .values = .{ qt.QVariant.new24(""), qt.QVariant.new24("none") } };
        self.item().onPaint(paint);
        return self;
    }
    pub fn deinit(self: *Droplet) void {
        for (self.values) |value| value.delete();
        allocator.destroy(self);
    }
    fn item(self: *Droplet) qt.QQuickPaintedItem {
        return .{ .ptr = @ptrCast(self.object.ptr) };
    }
    pub fn dispatch(self: *Droplet, call: i32, index: i32, args: qml.Args) !void {
        const type_id = qt.qmetatype_enums.Type.QString;
        if (call == qt.qobjectdefs_enums.Call.ReadProperty) {
            qt.QMetaType.destruct(type_id, args[0].?);
            _ = qt.QMetaType.construct(type_id, args[0].?, self.values[@intCast(index)].constData());
        } else if (call == qt.qobjectdefs_enums.Call.WriteProperty) {
            const value = qml.variant(type_id, args[0].?);
            const meta = value.metaType();
            defer meta.delete();
            const old = &self.values[@intCast(index)];
            if (meta.equals(old.constData(), value.constData())) {
                value.delete();
                return;
            }
            old.delete();
            old.* = value;
            // Paint and GUI property changes are serialized by Qt Quick.
            const rect = qt.QRect.new3();
            defer rect.delete();
            self.item().update1(rect);
            var signal_args = [_]?*anyopaque{null};
            Object.emit(self.object, index, &signal_args);
        } else if (call == qt.qobjectdefs_enums.Call.InvokeMetaMethod) switch (@as(Method, @enumFromInt(index))) {
            .materialCodeChanged, .colorChanged => {},
            .qml_getMaterialIconColor => {
                const knobs = qml.arg(?*const anyopaque, args, 1).* orelse return error.ExpectedMaterialKnobs;
                const library = try native_context.library();
                const value = library.function(.material_icon_color)(knobs);
                qt.QMetaType.destruct(type_id, args[0].?);
                _ = qt.QMetaType.construct(type_id, args[0].?, value);
            },
            .renderFailed => qt.QCoreApplication.exit1(1),
        };
    }
    fn render(self: *Droplet, painter: qt.QPainter) !void {
        const renderer = qt.QSvgRenderer.new();
        defer renderer.delete();
        painter.setRenderHint(qt.qpainter_enums.RenderHint.Antialiasing);
        const color = self.values[@intFromEnum(Field.color)].toString(allocator);
        defer allocator.free(color);
        if (!std.mem.eql(u8, color, "none")) {
            const svg = try std.mem.replaceOwned(u8, allocator, svg_template, "%1", color);
            defer allocator.free(svg);
            if (!renderer.load2(svg)) return error.DropletSvgInvalid;
        } else {
            const code = self.values[@intFromEnum(Field.materialCode)].toString(allocator);
            defer allocator.free(code);
            const recognized = if (code.len > 0) try qml.invoke(try native_context.consumables(), "isMaterialCodeRecognized(QString)", &.{self.values[@intFromEnum(Field.materialCode)]}) else qt.QVariant.new8(false);
            defer recognized.delete();
            if (recognized.toBool()) {
                // Recognized base codes are the database's six ASCII letters
                // and digits. Versions do not participate in the icon name.
                const path = try std.fmt.allocPrint(allocator, ":/lib/UI/icons/resin_droplets/{s}.svg", .{code[0..@min(6, code.len)]});
                defer allocator.free(path);
                // A recognized material with no packaged icon should still
                // display Unknown instead of a blank painted item.
                if (!renderer.load(if (qt.QFile.exists2(path)) path else unknown)) return error.DropletIconUnavailable;
            } else if (!renderer.load(unknown)) return error.DropletIconUnavailable;
        }
        const height = self.item().height();
        if (!std.math.isFinite(height) or height <= 0 or height > std.math.maxInt(i32)) return;
        const viewbox = renderer.viewBox();
        defer viewbox.delete();
        const size = viewbox.size();
        defer size.delete();
        const scaled = size.scaled(@intFromFloat(height), @intFromFloat(height), qt.qnamespace_enums.AspectRatioMode.KeepAspectRatio);
        defer scaled.delete();
        const width: f64 = @floatFromInt(scaled.width());
        const bounds = qt.QRectF.new6((self.item().width() - width) / 2, 0, width, @floatFromInt(scaled.height()));
        defer bounds.delete();
        renderer.render2(painter, bounds);
    }
    fn paint(item_: qt.QQuickPaintedItem, painter: qt.QPainter) callconv(.c) void {
        const self = Object.from(.{ .ptr = @ptrCast(item_.ptr) });
        self.render(painter) catch |failure| {
            std.log.err("{s}", .{@errorName(failure)});
            // paint() runs on the render thread. Deliver failure to the GUI
            // thread instead of calling QCoreApplication::exit from here.
            const empty = qt.QGenericArgument.new3();
            defer empty.delete();
            if (!qt.QMetaObject.invokeMethod3(self.object, "renderFailed", qt.qnamespace_enums.ConnectionType.QueuedConnection, empty))
                std.process.exit(1);
        };
    }
};
