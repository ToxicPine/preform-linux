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
    readonly property bool inches: Qt.application.arguments.indexOf("--inches") >= 0
    property var task
    property string baselineIds: "[]"
    property string baselineSupports: "[]"
    property int baselineCount: 0
    property int phase: 0
    property var flags
    property real actualVolume: -1
    property real expectedVolume: -1
    property real finalScale: -1

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_fit",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            flags: flags, actualVolumeMm3: actualVolume, expectedVolumeMm3: expectedVolume,
            scaleToMM: finalScale}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === baselineCount
            && JSON.stringify(info.scene.modelIds.map(String).sort()) === baselineIds
            && JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports
            && !history.canUndo && !history.canRedo, "live_project_changed");
    }
    function start(handle, callback, cancel) {
        verify(handle && handle.returnStatus === Task.I_Task.Initial, "task_missing");
        task = handle;
        task.returning.connect(callback);
        if (cancel) task.cancel();
        else task.start();
    }
    function metadata() {
        const rows = loader.readMetadata();
        verify(rows.length === 1, "processor_missing");
        flags = {hasError: rows[0].hasError, needsRepair: rows[0].needsRepair,
            likelyInches: rows[0].likelyInches, tooBig: rows[0].tooBig};
        verify(!flags.hasError && !flags.needsRepair, "unexpected_mesh_error");
        untouched();
        return rows[0];
    }
    function read(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "read_failed");
            const row = metadata();
            verify(row.tooBig === (argument("--expected-raw-large") === "true"),
                "raw_fit_classification");
            verify(!loader.createReadPhase(Native.ModelLoader.ScaleLarge), "fit_before_postprocess");
            phase = 2;
            start(loader.createReadPhase(Native.ModelLoader.PostProcess), postprocessed);
        } catch (error) { fail(error); }
    }
    function postprocessed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "postprocess_failed");
            if (inches) {
                const row = metadata();
                verify(row.likelyInches && !row.tooBig, "units_input_not_small");
                phase = 3;
                start(loader.createReadPhase(Native.ModelLoader.ScaleSmall), converted);
            } else chooseFit();
        } catch (error) { fail(error); }
    }
    function converted(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "units_conversion_failed");
            chooseFit();
        } catch (error) { fail(error); }
    }
    function chooseFit() {
        const row = metadata();
        verify(row.tooBig === (argument("--expected-post-large") === "true"),
            "postprocess_fit_classification");
        const action = argument("--action");
        if (action === "fit" || action === "cancel") {
            phase = 4;
            const handle = loader.createReadPhase(Native.ModelLoader.ScaleLarge);
            verify(!loader.createReadPhase(Native.ModelLoader.ScaleLarge)
                && loader.resultScene() === null, "pending_fit_reentered");
            start(handle, fitted, action === "cancel");
        } else {
            if (!row.tooBig)
                verify(!loader.createReadPhase(Native.ModelLoader.ScaleLarge), "unneeded_fit_started");
            assemble();
        }
    }
    function fitted(status) {
        try {
            untouched();
            if (argument("--action") === "cancel") {
                verify(status === Task.I_Task.Canceled && loader.resultScene() === null
                    && loader.readMetadata().length === 0 && loader.error.length > 0,
                    "fit_cancellation");
                Qt.exit(0);
                return;
            }
            verify(status === Task.I_Task.Succeeded, "fit_failed");
            verify(!metadata().tooBig, "model_still_too_big");
            verify(!loader.createReadPhase(Native.ModelLoader.ScaleLarge)
                && !loader.createReadPhase(Native.ModelLoader.ScaleSmall), "fitted_models_reused");
            assemble();
        } catch (error) { fail(error); }
    }
    function assemble() {
        phase = 5;
        start(loader.createReadPhase(Native.ModelLoader.Assemble), assembled);
    }
    function assembled(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "assembly_failed");
            untouched();
            const scene = loader.resultScene();
            const result = loader.resultMetadata();
            verify(scene && result.importedModelIds.length === 1
                && scene.modelCount === baselineCount + 1, "result_scene_missing");
            const id = result.importedModelIds[0];
            const model = scene.qml_modelIdToModel(id);
            const ignored = argument("--action") === "ignore";
            verify(result.largeModelIds.length === (ignored ? 1 : 0), "result_fit_classification");
            if (ignored) verify(String(result.largeModelIds[0]) === String(id), "large_model_identity");
            finalScale = model.pose.scaleToMM;
            if (argument("--action") === "fit")
                verify(finalScale > 0 && finalScale < (inches ? 25.4 : 1), "model_not_shrunk");
            else if (argument("--action") === "auto")
                verify(Math.abs(finalScale - 0.01) < 0.000001, "automatic_scale_missing");
            else verify(Math.abs(finalScale - (inches ? 25.4 : 1)) < 0.000001,
                "ignored_or_normal_model_scaled");
            if (inches) verify(model.pose.units === 2, "fitting_changed_units");
            const meshSize = Math.fround(Number(argument("--size")));
            const meshVolume = argument("--shape") === "rod" ? meshSize * 400
                : Math.pow(meshSize, 3) / (argument("--shape") === "cube" ? 1 : 6);
            expectedVolume = baselineCount * 1000 / 6 + meshVolume * Math.pow(Math.fround(finalScale), 3);
            actualVolume = result.volumeMm3;
            // Native fitting may rotate using float32 Qt matrices.
            verify(Math.abs(actualVolume - expectedVolume) < Math.max(0.0001, expectedVolume * 0.000002),
                "fitting_changed_mesh_geometry");
            verify(JSON.stringify(scene.modelIds.map(String).filter(function(existing) {
                return existing !== String(id);
            }).sort()) === baselineIds
                && JSON.stringify(scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                "existing_models_changed");
            for (const existing of info.scene.modelIds)
                verify(scene.qml_modelIdToModel(existing).pose.scaleToMM
                    === info.scene.qml_modelIdToModel(existing).pose.scaleToMM, "existing_model_scaled");
            verify(!loader.createReadPhase(Native.ModelLoader.ScaleLarge), "assembled_result_reused");
            verify(!loader.createReadTask("https://example.invalid/model.stl"), "remote_source_accepted");
            verify(scene.modelCount === baselineCount + 1
                && scene.visibleModelsVolume_withSupports_mm3 > 0, "snapshot_geometry_lifetime");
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
