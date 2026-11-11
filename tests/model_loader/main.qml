import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ModelLoader loader: Native.ModelLoader {}
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property string source
    property var task
    property var rows
    property var firstScene
    property string firstIds
    property int phase: 0
    property real processedVolume: -1
    property int baselineCount: 0
    property int baselineSupports: 0
    property string baselineIds: "[]"

    function option(name) { return Qt.application.arguments.indexOf(name) >= 0; }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_loader",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            nativeError: loader.error.indexOf("layout") >= 0 ? "layout" : "task",
            volumeMm3: processedVolume,
            modelStates: rows ? rows.map(function(row) { return {hasError: row.hasError,
                needsRepair: row.needsRepair, errors: row.errors.length,
                warnings: row.warnings.length}; }) : []}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === baselineCount
            && info.scene.haveSupportsModelIds.length === baselineSupports
            && JSON.stringify(info.scene.modelIds.map(String).sort()) === baselineIds
            && !history.canUndo && !history.canRedo,
            "loader_changed_live_project");
    }
    function start(handle, callback) {
        verify(handle, "task_missing");
        task = handle;
        handle.returning.connect(callback);
        handle.start();
    }
    function loaded(status) {
        try {
            phase = 1;
            untouched();
            if (option("--invalid")) {
                if (status === Task.I_Task.Failed) {
                    verify(loader.error.length > 0 && loader.readMetadata().length === 0,
                        "missing_task_error");
                } else {
                    verify(status === Task.I_Task.Succeeded, "invalid_file_status");
                    rows = loader.readMetadata();
                    verify((rows.length === 0 && loader.error.length > 0) || (rows.length > 0 && rows.every(function(row) {
                        return row.hasError && row.errors.length > 0 && !row.needsRepair;
                    })), "missing_model_errors");
                }
                verify(loader.resultScene() === null, "raw_error_created_scene");
                phase = 4;
                start(loader.createTask(source), invalidProcessed);
                return;
            }
            verify(status === Task.I_Task.Succeeded, "read_task_failed");
            rows = loader.readMetadata();
            verify(loader.error === "" && rows.length === 1, "read_metadata");
            verify(rows[0].hasError === false && rows[0].errors.length === 0
                && rows[0].needsRepair === option("--broken"), "repair_classification");
            verify(rows[0].warnings.length >= 0, "native_warnings");
            verify(loader.resultScene() === null, "raw_reader_processed_scene");
            if (option("--broken")) {
                Qt.exit(0);
                return;
            }
            phase = 2;
            start(loader.createTask(source), processed);
            verify(loader.resultScene() === null && !loader.createReadTask(source),
                "pending_processor_result");
        } catch (error) { fail(error); }
    }
    function processed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "processing_task_failed");
            untouched();
            const scene = loader.resultScene();
            verify(scene && loader.error === "" && scene.modelCount === baselineCount + 1,
                "processed_scene_missing");
            processedVolume = scene.visibleModelsVolume_withSupports_mm3;
            const metadata = loader.resultMetadata();
            verify(metadata.visibleModelCount === baselineCount + 1
                && metadata.importedModelIds.length === 1
                && scene.modelIds.map(String).indexOf(String(metadata.importedModelIds[0])) >= 0
                && Math.abs(metadata.volumeMm3 - (baselineCount + 1) * 1000 / 6) < 0.0001
                && scene.qml_modelIdToModel(metadata.importedModelIds[0]).pose.scaleToMM === 1,
                "processed_mesh_units_or_geometry");
            verify(processedVolume > 0, "processed_print_volume");
            verify(scene.haveSupportsModelIds.length === baselineSupports
                && !scene.qml_modelIdToModel(metadata.importedModelIds[0]).hasSupports,
                "unexpected_supports");
            for (const id of info.scene.modelIds) verify(scene.modelIds.map(String).indexOf(String(id)) >= 0,
                "existing_model_identity_changed");
            if (phase === 2) {
                firstScene = scene;
                firstIds = JSON.stringify(scene.modelIds.map(String));
                verify(loader.readMetadata().length === 0, "processed_task_exposed_raw_result");
                phase = 3;
                start(loader.createTask(source), processed);
            } else {
                verify(firstScene.modelCount === baselineCount + 1
                    && JSON.stringify(firstScene.modelIds.map(String)) === firstIds,
                    "snapshot_died_with_source_task");
                verify(JSON.stringify(scene.modelIds.map(String)) !== firstIds,
                    "independent_import_reused_model_identity");
                verify(rows.length === 1 && !rows[0].hasError, "metadata_snapshot_changed");
                Qt.exit(0);
            }
        } catch (error) { fail(error); }
    }
    function invalidProcessed(status) {
        try {
            untouched();
            if (status === Task.I_Task.Succeeded) {
                verify(loader.resultMetadata().importedModelIds.length === 0,
                    "invalid_file_imported_models");
            } else verify(status === Task.I_Task.Failed, "invalid_processing_status");
            verify(loader.resultScene() === null && loader.error.length > 0,
                "invalid_file_created_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function begin() {
        try {
            history.clear();
            baselineCount = info.scene.modelCount;
            baselineSupports = info.scene.haveSupportsModelIds.length;
            baselineIds = JSON.stringify(info.scene.modelIds.map(String).sort());
            verify(loader.readMetadata().length === 0 && loader.resultScene() === null,
                "unloaded_result_accepted");
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            source = Qt.application.arguments[index + 1];
            if (option("--remote")) {
                verify(loader.createReadTask("https://example.invalid/model.stl") === null
                    && loader.error.length > 0, "remote_source_accepted");
                Qt.exit(0);
                return;
            }
            task = loader.createReadTask(source);
            verify(task && task.returnStatus === Task.I_Task.Initial, "read_task_missing");
            verify(loader.createReadTask(source) === null && loader.createTask(source) === null,
                "concurrent_task_accepted");
            verify(loader.readMetadata().length === 0, "pending_read_result_accepted");
            if (option("--cancel")) {
                task.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Canceled && loader.readMetadata().length === 0
                            && loader.resultScene() === null && loader.error.length > 0,
                            "read_cancellation");
                        untouched();
                        Qt.exit(0);
                    } catch (error) { fail(error); }
                });
                task.cancel();
            } else {
                task.returning.connect(loaded);
                task.start();
            }
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            const index = Qt.application.arguments.indexOf("--target-form");
            if (index < 0) begin();
            else start(initial.createTask(Qt.application.arguments[index + 1]), function(status) {
                try {
                    verify(status === Task.I_Task.Succeeded && initial.applyResult(), "target_load");
                    verify(info.scene.modelCount === 1, "target_geometry");
                    begin();
                } catch (error) { fail(error); }
            });
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
