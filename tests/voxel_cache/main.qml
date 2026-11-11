import QtQml
import Voxels 1.0 as Voxels

Timer {
    running: true
    interval: 1
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            const cache = Voxels.VoxelizationCache;
            const initial = cache.enabled;
            verify(typeof initial === "boolean", "native_cache_missing");
            let changes = 0;
            const changed = function() { changes++; };
            cache.enabledChanged.connect(changed);
            cache.enabled = !initial;
            verify(cache.enabled === !initial && changes === 1, "native_cache_setter");
            cache.enabled = initial;
            verify(changes === 2 && cache.enabled === initial, "native_cache_restore");
            cache.enabledChanged.disconnect(changed);
            verify(typeof cache.qml_AddVoxelization === "function", "native_voxelization_entry_missing");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "voxel_cache",
                code: typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
