import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormLinux 1.0 as Desktop
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ModelLoader loader: Native.ModelLoader {}
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string sourcePath: argument("--source-path")
    readonly property QtObject sourceModel: QtObject { property string name: check.sourcePath }
    readonly property QtObject sourceScene: QtObject {
        property var modelIds: ["source"]
        function qml_modelIdToModel(id) { return check.sourceModel; }
    }
    readonly property Desktop.FileWatcher watcher: Desktop.FileWatcher {
        onModelFileUpdated: function(ids, urls, userInvoked) {
            if (check.phase !== 1) return;
            try {
                check.verify(!userInvoked && ids.length === 1 && urls.length === 1,
                    "source_change_notification");
                check.resume();
            } catch (error) { check.fail(error); }
        }
    }
    property var readTask
    property var processTask
    property var before
    property var initialTask
    property int baselineCount: 0
    property string baselineIds: "[]"
    property string baselineSupports: "[]"
    property real measuredVolume: -1
    property int phase: 0
    property int workerPhase: -1

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function option(name) { return Qt.application.arguments.indexOf(name) >= 0; }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_resume",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            volumeMm3: measuredVolume}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === baselineCount
            && JSON.stringify(info.scene.modelIds.map(String).sort()) === baselineIds
            && JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports
            && !history.canUndo && !history.canRedo,
            "private_processing_changed_project");
    }
    function read(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "read_failed");
            before = loader.readMetadata();
            verify(before.length === 1, "read_metadata_missing");
            if (option("--invalid")) {
                verify(before[0].hasError && !loader.processReadResult(true)
                    && loader.readMetadata()[0].hasError, "invalid_read_result_processed");
                if (option("--staged"))
                    verify(!loader.createReadPhase(Native.ModelLoader.Repair)
                        && !loader.createReadPhase(Native.ModelLoader.PostProcess)
                        && !loader.createReadPhase(Native.ModelLoader.Assemble),
                        "invalid_read_started_phase");
                untouched();
                Qt.exit(0);
                return;
            }
            verify(!before[0].hasError && before[0].needsRepair === option("--broken"),
                "initial_repair_state");
            phase = 1;
            watcher.update(sourceScene);
            // The driver atomically replaces the source with invalid bytes.
            // Processing starts only after the watcher observes that change.
            console.info(JSON.stringify({event: "reader_ready", case: "model_resume"}));
        } catch (error) { fail(error); }
    }
    function resume() {
        phase = 2;
        if (option("--staged")) {
            verify(!loader.createReadPhase(-1) && !loader.createReadPhase(99)
                && !loader.createReadPhase(Native.ModelLoader.Assemble),
                "invalid_phase_order");
            if (option("--broken") && !option("--ignore-repair"))
                startWorker(Native.ModelLoader.Repair);
            else {
                if (!option("--broken"))
                    verify(!loader.createReadPhase(Native.ModelLoader.Repair),
                        "unneeded_repair_started");
                startWorker(Native.ModelLoader.PostProcess);
            }
            return;
        }
        const repair = !option("--ignore-repair");
        processTask = loader.processReadResult(repair, option("--inches"));
        verify(processTask && processTask.returnStatus === Task.I_Task.Initial,
            "processing_task_missing");
        verify(loader.processReadResult(repair) === null && loader.resultScene() === null,
            "processing_started_twice");
        processTask.returning.connect(processed);
        if (option("--cancel-processing")) processTask.cancel();
        else processTask.start();
    }
    function startWorker(kind) {
        workerPhase = kind;
        phase = 10 + kind;
        processTask = loader.createReadPhase(kind);
        verify(processTask && processTask.returnStatus === Task.I_Task.Initial,
            "worker_task_missing");
        verify(!loader.createReadPhase(kind) && !loader.processReadResult(true)
            && loader.resultScene() === null, "pending_worker_reentered");
        processTask.returning.connect(workerReturned);
        const cancel = (kind === Native.ModelLoader.Repair && option("--cancel-repair"))
            || (kind === Native.ModelLoader.PostProcess && option("--cancel-postprocess"))
            || (kind === Native.ModelLoader.Assemble && option("--cancel-assemble"));
        if (cancel) processTask.cancel();
        else processTask.start();
    }
    function workerReturned(status) {
        try {
            untouched();
            if (option("--cancel-repair") || option("--cancel-postprocess")
                || option("--cancel-assemble")) {
                const canceled = (workerPhase === Native.ModelLoader.Repair && option("--cancel-repair"))
                    || (workerPhase === Native.ModelLoader.PostProcess && option("--cancel-postprocess"))
                    || (workerPhase === Native.ModelLoader.Assemble && option("--cancel-assemble"));
                if (canceled) {
                    verify(status === Task.I_Task.Canceled && loader.resultScene() === null
                        && loader.error.length > 0 && loader.readMetadata().length === 0,
                        "worker_cancellation");
                    Qt.exit(0);
                    return;
                }
            }
            verify(status === Task.I_Task.Succeeded, "worker_failed");
            if (workerPhase === Native.ModelLoader.Assemble) {
                processed(status);
                return;
            }
            const rows = loader.readMetadata();
            verify(rows.length === 1 && !rows[0].hasError
                && rows[0].needsRepair === (option("--broken") && option("--ignore-repair")),
                "worker_metadata");
            verify(loader.resultScene() === null && !loader.processReadResult(true),
                "worker_result_exposed_as_scene");
            if (workerPhase === Native.ModelLoader.Repair)
                startWorker(Native.ModelLoader.PostProcess);
            else startWorker(Native.ModelLoader.Assemble);
        } catch (error) { fail(error); }
    }
    function processed(status) {
        try {
            phase = 3;
            untouched();
            if (option("--cancel-processing")) {
                verify(status === Task.I_Task.Canceled && loader.resultScene() === null
                    && loader.error.length > 0, "processing_cancel_failed");
                Qt.exit(0);
                return;
            }
            verify(status === Task.I_Task.Succeeded, "processing_failed");
            const scene = loader.resultScene();
            verify(scene && scene.modelCount === baselineCount + 1 && loader.error === "",
                "retained_models_not_processed");
            const metadata = loader.resultMetadata();
            measuredVolume = metadata.volumeMm3;
            verify(metadata.importedModelIds.length === 1, "imported_model_missing");
            const imported = String(metadata.importedModelIds[0]);
            verify(scene.modelIds.map(String).indexOf(imported) >= 0
                && info.scene.modelIds.map(String).indexOf(imported) < 0
                && Math.abs(scene.qml_modelIdToModel(metadata.importedModelIds[0]).pose.scaleToMM
                    - (option("--inches") ? 25.4 : 1)) < 0.000001,
                "imported_identity_or_units");
            verify(JSON.stringify(scene.modelIds.map(String).filter(function(id) {
                return id !== imported;
            }).sort()) === baselineIds
                && JSON.stringify(scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                "existing_models_or_supports_changed");
            for (const id of info.scene.modelIds)
                verify(scene.qml_modelIdToModel(id).pose.scaleToMM
                    === info.scene.qml_modelIdToModel(id).pose.scaleToMM,
                    "existing_model_units_changed");
            // An intentionally unrepaired open mesh has no well-defined solid
            // volume. Its native repair flag below must remain set instead.
            // SDK volume uses the determinant of a float32 Qt pose matrix.
            const matrixScale = Math.fround(option("--inches") ? 25.4 : 1);
            if (!option("--broken") || !option("--ignore-repair"))
                verify(Math.abs(metadata.volumeMm3
                    - (baselineCount + Math.pow(matrixScale, 3)) * 1000 / 6) < 0.0001,
                    "retained_geometry_changed");
            const after = loader.readMetadata();
            verify(after.length === 1 && !after[0].hasError
                && after[0].needsRepair === (option("--broken") && option("--ignore-repair")),
                "repair_choice_not_respected");
            verify(before[0].needsRepair === option("--broken"), "read_snapshot_changed");
            const ids = JSON.stringify(scene.modelIds.map(String));
            verify(loader.processReadResult(true) === null, "consumed_read_result_reused");
            verify(loader.createReadPhase(Native.ModelLoader.Assemble) === null,
                "assembled_result_reused");
            verify(loader.createReadTask("https://example.invalid/model.stl") === null,
                "remote_source_accepted");
            verify(scene.modelCount === baselineCount + 1 && JSON.stringify(scene.modelIds.map(String)) === ids,
                "snapshot_lost_after_pipeline_destruction");
            verify(scene.visibleModelsVolume_withSupports_mm3 > 0,
                "snapshot_geometry_lost_after_pipeline_destruction");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function begin() {
        try {
            history.clear();
            baselineCount = info.scene.modelCount;
            baselineIds = JSON.stringify(info.scene.modelIds.map(String).sort());
            baselineSupports = JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort());
            verify(loader.processReadResult(true) === null, "unloaded_read_processed");
            readTask = loader.createReadTask(argument("--source-url"));
            verify(readTask && loader.processReadResult(true) === null,
                "pending_read_processed");
            readTask.returning.connect(read);
            readTask.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            const target = argument("--target-form");
            if (!target) begin();
            else {
                initialTask = initial.createTask(target);
                verify(initialTask, "target_task_missing");
                initialTask.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Succeeded && initial.applyResult(), "target_load");
                        verify(info.scene.modelCount === 1
                            && info.scene.haveSupportsModelIds.length === 1, "target_geometry");
                        begin();
                    } catch (error) { fail(error); }
                });
                initialTask.start();
            }
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
