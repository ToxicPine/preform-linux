import QtQml
import LibPreForm.Native 1.0 as Native
import NativeProjectSnapshotFixture 1.0
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectSnapshotFixture fixture: ProjectSnapshotFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    property var task
    property var retained
    property var observed
    readonly property bool sls: argument("--technology") === "sls"
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_snapshot",
            code:typeof error === "string" ? error : "qml_exception",
            observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function loaded() {
        const info = Native.ProjectInfo;
        const original = fixture.snapshot(info, 0);
        observed = {status:original.status, machineTypeSize:original.machineTypeSize, printerTypeSize:original.printerTypeSize, count:original.scene?.modelCount,
            printer:original.printerType?.productNameString};
        verify(original.status === 1 && original.scene && original.scene.modelCount === 2,
            "native_scene_snapshot");
        verify(original.scene.machineTypeIdString === (sls ? "FS30-1-0" : "FORM-4-0"), "native_machine");
        verify(original.printerType.productNameString === (sls ? "Fuse 1+" : "Form 4"), "native_printer_type");
        verify(original.scene !== info.scene && original.scene.visibleModelCount === info.scene.visibleModelCount,
            "independent_snapshot_wrapper");
        verify(commands.duplicateBuildVolume(0) === 1, "duplicate");
        const copy = fixture.snapshot(info, 1);
        verify(copy.status === 1 && copy.scene.modelCount === 2
            && copy.printerType.productNameString === original.printerType.productNameString, "second_volume");
        retained = copy.scene;
        commands.removeBuildVolume(1);
        verify(retained.modelCount === 2 && original.scene.modelCount === 2, "removed_volume_lifetime");
        const missing = fixture.snapshot(info, 1), negative = fixture.snapshot(info, -1);
        verify(missing.status === 0 && negative.status === 0
            && missing.outputsUntouched && negative.outputsUntouched, "invalid_volume");
        Native.CommandHistory.undo();
        verify(info.buildVolumeCount === 2 && retained.modelCount === 2, "undo_remove");
        const afterUndo = fixture.snapshot(info, 1);
        verify(afterUndo.status === 1 && afterUndo.scene.modelCount === 2, "restored_volume_snapshot");
        verify(fixture.release(copy.scene) && retained === null, "snapshot_owner_release");
        verify(fixture.release(original.scene) && fixture.release(afterUndo.scene), "snapshot_cleanup");
        Qt.exit(0);
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(status => {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); loaded(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
