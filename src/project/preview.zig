//! Render native previews with an OpenGL context owned through libqt6zig.
const qt = @import("libqt6zig");
const native = @import("../native/abi.zig");

pub const Mode = enum(i32) { build_volume = 0, all_models = 1, visible_models = 2 };

// Defaults from the pinned makeThumbnailTaskHelper: isometric, perspective,
// an 820-pixel bounding square, and an automatically computed projection matrix.
pub const ThumbnailSettings = extern struct {
    mode: Mode,
    azimuth: f32 = 45,
    elevation: f32 = 35.264,
    width: i32 = 820,
    height: i32 = 820,
    perspective: bool = true,
    custom_projection: bool = false,
    padding: u16 = 0,
    projection: [16]f32 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
    projection_flags: i32 = 0,
};
comptime {
    if (@sizeOf(ThumbnailSettings) != 92 or @offsetOf(ThumbnailSettings, "projection") != 24)
        @compileError("Native thumbnail settings layout changed");
}

extern fn preform_render_thumbnail(usize, *const anyopaque, *const ThumbnailSettings, qt.QImage) callconv(.c) c_int;

pub const Renderer = struct {
    context: qt.QOpenGLContext,
    surface: qt.QOffscreenSurface,

    pub fn create() !Renderer {
        const format = qt.QSurfaceFormat.new();
        defer format.delete();
        // Upstream uses QOpenGLFunctions_2_1, including compatibility functions.
        format.setVersion(2, 1);
        format.setProfile(qt.qsurfaceformat_enums.OpenGLContextProfile.NoProfile);
        format.setRenderableType(qt.qsurfaceformat_enums.RenderableType.OpenGL);
        const context = qt.QOpenGLContext.new();
        errdefer context.delete();
        context.setFormat(format);
        if (!context.create()) return error.ThumbnailOpenGLContextUnavailable;
        const actual_format = context.format();
        defer actual_format.delete();
        const surface = qt.QOffscreenSurface.new();
        errdefer surface.delete();
        surface.setFormat(actual_format);
        surface.create();
        if (!surface.isValid()) return error.ThumbnailSurfaceUnavailable;
        return .{ .context = context, .surface = surface };
    }

    pub fn deinit(self: Renderer) void {
        self.context.delete();
        self.surface.delete();
    }

    pub fn render(self: Renderer, library: native.Library, scene: *const anyopaque, mode: Mode) !qt.QImage {
        const previous = qt.QOpenGLContext.currentContext();
        const previous_surface = if (previous.ptr != null) previous.surface() else qt.QSurface{ .ptr = null };
        if (!self.context.makeCurrent(self.surface)) return error.ThumbnailContextActivationFailed;
        defer {
            self.context.doneCurrent();
            if (previous.ptr != null and previous_surface.ptr != null)
                _ = previous.makeCurrent(previous_surface);
        }
        const version = qt.QOpenGLVersionProfile.new();
        defer version.delete();
        version.setVersion(2, 1);
        version.setProfile(qt.qsurfaceformat_enums.OpenGLContextProfile.NoProfile);
        // The factory owns this function table for the context's lifetime.
        const functions = qt.QOpenGLVersionFunctionsFactory.get2(version, self.context);
        if (functions.ptr == null or !functions.initializeOpenGLFunctions())
            return error.ThumbnailOpenGLFunctionsUnavailable;
        const image = qt.QImage.new();
        errdefer image.delete();
        const settings: ThumbnailSettings = .{ .mode = mode };
        const status = preform_render_thumbnail(
            library.base,
            scene,
            &settings,
            image,
        );
        if (status < 0) return error.NativeThumbnailRenderingFailed;
        return image;
    }
};
