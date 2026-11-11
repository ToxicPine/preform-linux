import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    property int printerType: -1
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "native_camera_policy",
            code: typeof error === "string" ? error : "qml_exception", printerType,
            factoryCode: factory.error, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            factory.cameraPolicy({});
            verify(factory.error === "ExpectedMachineTypeModel", "invalid_machine_rejected");
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            for (const name of [0, 2, 6, 11, 12, 13])
                verify(entries.some(value => value.name === name), "required_native_machine_family_available");
            for (const entry of entries) {
                printerType = entry.name;
                const policy = factory.cameraPolicy(entry.machineType);
                verify(policy && factory.error === "", "native_camera_policy");
                // Original desktop enum values and aspect-ratio table: Form4
                // snapshots are portrait, Fuse streams are landscape. Clerk
                // has its own portrait ratio.
                const snapshot = [0, 1, 2, 3, 4].includes(printerType);
                const stream = [11, 12, 13].includes(printerType);
                const aspect = printerType === 4 ? 9 / 16 : snapshot ? 3 / 4 : stream ? 5 / 4 : 4 / 3;
                verify(policy.stream_available === (snapshot || stream)
                    && policy.snapshot_mode === snapshot && policy.rtsp === (printerType === 13),
                    "camera_modes_match_desktop_families");
                verify(Math.abs(policy.aspect_ratio - aspect) < 1e-12, "native_aspect_matches_desktop_table");
            }
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 20000; running: true; onTriggered: check.fail("timeout") }
}
