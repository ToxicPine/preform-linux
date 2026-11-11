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
    property var task
    property string baselineIds: "[]"
    property string baselineSupports: "[]"
    property int baselineCount: 0
    property int phase: 0
    property real observedVolume: -1
    property real expectedVolume: -1
    property var modelStates: []

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_sizes",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            observedVolumeMm3: observedVolume, expectedVolumeMm3: expectedVolume,
            modelStates: modelStates}));
        Qt.exit(1);
    }
    function start(handle, callback) {
        verify(handle, "task_missing");
        task = handle;
        task.returning.connect(callback);
        task.start();
    }
    function states(rows) {
        modelStates = rows.map(function(row) { return {hasError: row.hasError,
            needsRepair: row.needsRepair, likelyInches: row.likelyInches,
            errors: row.errors.length, warnings: row.warnings.length}; });
    }
    function read(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "reader_failed");
            const rows = loader.readMetadata();
            states(rows);
            verify(rows.length === 1 && !rows[0].hasError && !rows[0].needsRepair,
                "unexpected_mesh_repair");
            const inches = Qt.application.arguments.indexOf("--inches") >= 0;
            verify(rows[0].likelyInches === (argument("--expected-read-small") === "true"),
                "reader_size_classification");
            phase = 2;
            if (Qt.application.arguments.indexOf("--staged") >= 0) {
                verify(!loader.createReadPhase(Native.ModelLoader.ScaleSmall),
                    "scaling_before_postprocess");
                start(loader.createReadPhase(Native.ModelLoader.PostProcess), postprocessed);
            } else start(loader.processReadResult(false, inches), processed);
        } catch (error) { fail(error); }
    }
    function postprocessed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "postprocess_failed");
            const rows = loader.readMetadata();
            states(rows);
            const inches = Qt.application.arguments.indexOf("--inches") >= 0;
            verify(rows.length === 1
                && rows[0].likelyInches === (inches || argument("--expected-small") === "true"),
                "postprocess_size_classification");
            verify(!loader.createReadPhase(Native.ModelLoader.PostProcess),
                "postprocess_repeated");
            phase = 3;
            if (inches) start(loader.createReadPhase(Native.ModelLoader.ScaleSmall), scaled);
            else {
                if (argument("--expected-small") !== "true")
                    verify(!loader.createReadPhase(Native.ModelLoader.ScaleSmall),
                        "normal_model_scaled");
                start(loader.createReadPhase(Native.ModelLoader.Assemble), processed);
            }
        } catch (error) { fail(error); }
    }
    function scaled(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "scale_failed");
            const rows = loader.readMetadata();
            states(rows);
            verify(rows.length === 1
                && rows[0].likelyInches === (argument("--expected-small") === "true"),
                "scaled_size_classification");
            verify(!loader.createReadPhase(Native.ModelLoader.ScaleSmall)
                && loader.resultScene() === null, "scaled_models_reused");
            phase = 4;
            start(loader.createReadPhase(Native.ModelLoader.Assemble), processed);
        } catch (error) { fail(error); }
    }
    function processed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "processing_failed");
            const metadata = loader.resultMetadata();
            observedVolume = metadata.volumeMm3;
            verify(loader.error === "" && metadata.importedModelIds.length === 1,
                "import_metadata_missing");
            const scene = loader.resultScene();
            const scale = Number(argument("--expected-scale"));
            verify(scene && Math.abs(scene.qml_modelIdToModel(metadata.importedModelIds[0]).pose.scaleToMM
                - scale) < 0.000001, "result_model_units");
            const meshSize = Math.fround(Number(argument("--size")));
            expectedVolume = baselineCount * 1000 / 6
                + Math.pow(meshSize * Math.fround(scale), 3) / 6;
            verify(Math.abs(metadata.volumeMm3 - expectedVolume) < 0.0001,
                "result_model_geometry");
            const expected = argument("--expected-small") === "true";
            verify(metadata.smallModelIds.length === (expected ? 1 : 0),
                "native_size_classification");
            if (expected)
                verify(String(metadata.smallModelIds[0]) === String(metadata.importedModelIds[0]),
                    "small_model_identity");
            verify(metadata.visibleModelCount === baselineCount + 1
                && info.scene.modelCount === baselineCount
                && JSON.stringify(info.scene.modelIds.map(String).sort()) === baselineIds
                && JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports
                && !history.canUndo && !history.canRedo,
                "size_check_changed_project");
            verify(loader.createReadTask("https://example.invalid/model.stl") === null,
                "remote_source_accepted");
            verify(metadata.smallModelIds.length === (expected ? 1 : 0),
                "size_snapshot_lifetime");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function begin() {
        history.clear();
        baselineCount = info.scene.modelCount;
        baselineIds = JSON.stringify(info.scene.modelIds.map(String).sort());
        baselineSupports = JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort());
        phase = 1;
        start(loader.createReadTask(argument("--source-url")), read);
    }
    onTriggered: {
        try {
            const target = argument("--target-form");
            if (!target) begin();
            else start(initial.createTask(target), function(status) {
                try {
                    verify(status === Task.I_Task.Succeeded && initial.applyResult(), "target_load");
                    verify(info.scene.modelCount === 1
                        && info.scene.haveSupportsModelIds.length === 1, "target_geometry");
                    begin();
                } catch (error) { fail(error); }
            });
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout");
    }
}
