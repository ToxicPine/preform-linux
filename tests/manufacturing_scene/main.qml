import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import ManufacturingSceneFixture 1.0

Timer {
    id: check
    running: true
    interval: 1
    readonly property SceneProbe probe: SceneProbe {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var task
    property int phase: 0
    property var firstDescription
    property string firstKnobs: ""
    property var uploadMetrics: ({})
    function verify(ok, code) { if (!ok) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function fail(error) {
        probe.reportFailure(JSON.stringify({event:"test_failure",case:"manufacturing_scene",
            code:typeof error === "string" ? error : "qml_exception",phase,
            line:typeof error === "string" ? 0 : error.lineNumber || 0,metrics:uploadMetrics}));
        Qt.exit(1);
    }
    function load(url) {
        task = loader.createTask(url);
        verify(task && loader.error === "", "project_load_task");
        task.returning.connect(loaded);
        task.start();
    }
    function validate(info, volume) {
        verify(info.version === 1 && info.quantity === 3, "original_schema_version_and_quantity");
        verify(info.numVisibleModels === 1 && Object.keys(info.modelsData).length === 1, "native_model_count");
        verify(Math.abs(info.modelsVolume_withSupports_mm3 - volume) < 0.001, "native_model_volume");
        verify(info.numLayers > 0 && info.averageModelLayerThickness_mm > 0, "native_layer_metrics");
        verify(Math.abs(info.averageModelLayerThickness_mm - (phase === 2 ? 0.05 : 0.1)) < 0.000001,
            "snapshot_preserves_layer_thickness");
        verify(info.material === "FLGPBK05" && info.machineTypeId === "FORM-4-0", "native_material_identity");
        verify(!info.adaptiveThicknessActive, "native_fixed_thickness");
        verify(/^\{[0-9a-f-]{36}\}$/.test(info.scene_hash), "native_scene_hash");
        verify(info.preform_fullVersionString.startsWith("3.64.2") && info.preform_buildNumber === "665"
            && info.preform_gitCommit.length === 40, "native_build_provenance");
        verify(Object.keys(info.segmentData).length > 0, "native_scene_segment_data");
        for (const [id, model] of Object.entries(info.modelsData)) {
            verify(/^\{[0-9a-f-]{36}\}$/.test(id), "original_model_uuid_format");
            verify(model.displayName.includes("quoted-λ") && Object.keys(model).length > 1,
                "native_model_segment_data_and_name");
        }
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult() && loader.error === "", "apply_project");
            const index = probe.capture(Native.ProjectInfo.scene,Native.ProjectInfo.activeKnobs);
            const info = probe.description(index,3);
            validate(info, phase === 2 ? 27 : 125);
            const fields = probe.uploadFields(index);
            uploadMetrics = {volume:fields.volume_ml,unsupported:fields.unsupported_volume_ml,
                width:fields.size_width_mm,height:fields.size_height_mm,depth:fields.size_depth_mm};
            verify(fields.file_name === "scene.form" && fields.file_type === "FORM"
                && fields.machine_type_id === "FORM-4-0", "original_upload_identity");
            const volume_ml = phase === 2 ? "0.027" : "0.125";
            verify(fields.volume_ml === volume_ml && fields.unsupported_volume_ml === volume_ml,
                "original_upload_volume_units_and_format");
            const extent = phase === 2 ? "3" : "5";
            // Black V5's pinned XY correction is 1.00524 at 100µm and
            // 1.00453 at 50µm. Upload bounds include it; volume stays mm³.
            const correctedXY = phase === 2 ? "3.01359" : "5.0262";
            verify(fields.size_width_mm === correctedXY && fields.size_height_mm === correctedXY
                && fields.size_depth_mm === extent, "native_upload_dimensions");
            const blob = JSON.parse(fields.model_data_blob);
            verify(blob.quantity === 1 && blob.modelsVolume_withSupports_mm3 === info.modelsVolume_withSupports_mm3
                && blob.material === info.material && blob.scene_hash === info.scene_hash,
                "native_upload_model_blob");
            if (phase === 4) {
                verify(index === 0, "saved_snapshot_reopened_after_destruction");
                probe.clear();
                Qt.exit(0);
                return;
            }
            verify(probe.description(0,1).numVisibleModels === 0, "empty_snapshot_survives_replacement");
            if (phase === 1) {
                firstDescription = info;
                firstKnobs = JSON.stringify(probe.knobs(index));
                phase = 2;
                Qt.callLater(() => { try { load(argument("--second-project")); } catch(error) { fail(error); } });
            } else {
                const retained = probe.description(1,3);
                verify(retained.scene_hash === firstDescription.scene_hash
                    && retained.modelsVolume_withSupports_mm3 === firstDescription.modelsVolume_withSupports_mm3
                    && JSON.stringify(retained.modelsData) === JSON.stringify(firstDescription.modelsData),
                    "snapshot_survives_source_scene_destruction");
                verify(JSON.stringify(probe.knobs(1)) === firstKnobs, "snapshot_preserves_knobs");
                verify(info.scene_hash !== retained.scene_hash, "independent_scene_identity");
                phase = 3;
                task = probe.save(1,argument("--saved-project"));
                verify(task, "native_snapshot_save_task");
                task.returning.connect(saved);
                // The live project contains the second cube. Destroy the first
                // snapshot before starting its save task to exercise ownership.
                probe.clear();
                task.start();
            }
        } catch(error) { fail(error); }
    }
    function saved(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "native_snapshot_save_succeeded");
            phase = 4;
            Qt.callLater(() => { try { load(argument("--saved-project")); } catch(error) { fail(error); } });
        } catch(error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(probe.capture(Native.ProjectInfo.scene,Native.ProjectInfo.activeKnobs) === 0, "capture_empty");
            verify(probe.description(0,1).numVisibleModels === 0, "empty_model_count");
            phase = 1;
            load(argument("--first-project"));
        } catch(error) { fail(error); }
    }
}
