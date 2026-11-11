import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property bool produce: Qt.application.arguments.indexOf("--produce") >= 0
    readonly property int observedModels: info.scene.modelCount
    property var task
    property int phase: 0
    property string profileId
    property string material
    property string source

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        verify(index >= 0, "missing_argument");
        return Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "project_import_models",
            code: typeof error === "string" ? error : "qml_exception", phase: phase}));
        Qt.exit(1);
    }
    function start(handle, next) {
        verify(handle, "task_factory");
        task = handle;
        phase = next;
        const callback = function(status) {
            handle.returning.disconnect(callback);
            try { completed(status); } catch (error) { fail(error); }
        };
        handle.returning.connect(callback);
        handle.start();
    }
    function verifyTarget(count) {
        verify(info.buildVolumeCount === 2 && info.activeBuildVolumeIndex === 1, "target_volume_selection");
        verify(info.projectName === "Target project λ" && info.activeBuildVolumeDisplayName === "Target volume β", "target_names");
        verify(String(info.activePrintSetting.id) === profileId && info.activePrintSetting.versionedMaterialCode === material, "target_print_setting");
        verify(info.scene.modelCount === count && observedModels === count, "imported_model_count");
    }
    function completed(status) {
        verify(status === Task.I_Task.Succeeded, "native_task_failed");
        if (phase === 1 && produce) {
            verify(loader.applyResult(), "producer_load");
            verify(factory.duplicateBuildVolume(0) === 1, "producer_duplicate");
            factory.renameBuildVolume(0, "Source first");
            factory.renameBuildVolume(1, "Source second");
            start(factory.saveProject(argument("--save-url")), 2);
        } else if (phase === 2 && produce) {
            Qt.exit(0);
        } else if (phase === 1) {
            verify(loader.resultMetadata().buildVolumeCount === 2, "source_volume_count");
            verify(loader.embeddedProfiles().length === 2, "source_profiles");
            const prepared = loader.prepareModelsResult();
            verify(prepared.length === 2 && prepared[0] !== prepared[1]
                && prepared[0].modelCount === 1 && prepared[1].modelCount === 1, "prepared_source_volumes");
            verify(loader.applyPreparedSupports(prepared[0], {}) && loader.applyPreparedSupports(prepared[1], {}), "prepared_volume_tokens");
            const clear = {};
            clear[String(prepared[0].modelIds[0])] = null;
            verify(loader.applyPreparedSupports(prepared[0], clear), "edit_first_prepared_volume");
            verify(!loader.applyPreparedSupports(prepared[0], {})
                && loader.applyPreparedSupports(prepared[1], {}), "volume_invalidation_scope");
            verify(loader.retargetModelsResult(info.activePrintSetting), "retarget_multiple_volumes");
            const matches = loader.preparedSupportSettingsMatch();
            verify(matches.length === 2 && matches[0] === true && matches[1] === true, "retarget_multiple_volume_settings");
            const retargeted = loader.prepareModelsResult();
            verify(retargeted.length === 2 && retargeted[0].modelCount === 1
                && retargeted[1].modelCount === 1, "retarget_multiple_volume_geometry");
            const merged = loader.mergedModelsScene();
            verify(merged && merged.modelCount === 2 && merged.modelIds.length === 2,
                "merge_multiple_volumes");
            verify(String(merged.modelIds[0]) !== String(merged.modelIds[1]),
                "merge_duplicate_model_identity");
            verifyTarget(0);
            verify(!history.canUndo && !history.canRedo, "preflight_merge_changed_history");
            verify(!loader.applyPreparedSupports(prepared[1], {}), "retargeted_volume_token_accepted");
            loader.discardModelsResult();
            verify(!loader.applyPreparedSupports(prepared[0], {})
                && !loader.applyPreparedSupports(prepared[1], {}), "discarded_volume_tokens");
            verify(prepared[0].modelCount === 1 && prepared[1].modelCount === 1, "discarded_snapshots_changed");
            verify(loader.importModelsResult(), "native_models_import");
            verifyTarget(2);
            verify(!loader.importModelsResult() && !loader.importResult() && !loader.applyResult(), "consumed_result_reused");
            history.undo();
            verifyTarget(0);
            history.redo();
            verifyTarget(2);
            start(loader.createImportTask(source), 3);
        } else if (phase === 3) {
            verify(loader.importModelsResult(), "second_models_import");
            verifyTarget(4);
            history.undo();
            verifyTarget(2);
            history.redo();
            verifyTarget(4);
            factory.switchToBuildVolume(0);
            verify(info.scene.modelCount === 0, "inactive_volume_modified");
            factory.switchToBuildVolume(1);
            start(factory.saveProject(argument("--save-url")), 4);
        } else if (phase === 4) {
            verifyTarget(4);
            Qt.exit(0);
        } else throw "unexpected_phase";
    }
    onTriggered: {
        try {
            source = argument("--source-url");
            if (produce) {
                start(loader.createTask(source), 1);
                return;
            }
            verify(factory.duplicateBuildVolume(0) === 1, "target_duplicate");
            factory.setProjectName("Target project λ");
            factory.renameBuildVolume(0, "Untouched volume");
            factory.renameBuildVolume(1, "Target volume β");
            factory.switchToBuildVolume(1);
            profileId = String(info.activePrintSetting.id);
            material = info.activePrintSetting.versionedMaterialCode;
            history.clear();
            verify(!loader.importModelsResult(), "unloaded_result_accepted");
            start(loader.createImportTask(source), 1);
            verify(!loader.importModelsResult(), "pending_result_accepted");
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
