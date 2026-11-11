//! Owning desktop ProjectManager used by the SDK's native HTTP command executor.
const qt = @import("libqt6zig");
const Library = @import("../native/abi.zig").Library;
const Shared = @import("../native/shared.zig").Shared;
extern fn preform_http_projects_create(usize, qt.QObject, qt.QObject, qt.QObject, usize, *Shared) callconv(.c) c_int;

pub const DesktopProjects = struct {
    library: Library,
    shared: Shared,

    pub fn create(library: Library, provider: qt.QObject, scene: qt.QObject, history: qt.QObject, maximum_volumes: usize) !DesktopProjects {
        var shared: Shared = .{};
        if (preform_http_projects_create(library.base, provider, scene, history, maximum_volumes, &shared) != 1)
            return error.HttpProjectManagerCreationFailed;
        return .{ .library = library, .shared = shared };
    }

    pub fn deinit(self: *DesktopProjects) void {
        self.shared.release(self.library);
    }
};
