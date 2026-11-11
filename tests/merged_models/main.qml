import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectLoader target: Native.ProjectLoader {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property QtObject wrongType: QtObject {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property var task
    property var sourceScene
    property var merged
    property string source
    property string existingId
    property string profileId
    property int phase: 0

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "merged_models",
            code: typeof error === "string" ? error : "qml_exception", phase: phase}));
        Qt.exit(1);
    }
    function liveUnchanged(redo) {
        verify(info.buildVolumeCount === 2 && info.activeBuildVolumeIndex === 1,
            "live_volume_selection_changed");
        verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 1
            && String(info.scene.modelIds[0]) === existingId, "live_scene_changed");
        verify(String(info.activePrintSetting.id) === profileId
            && info.activeBuildVolumeDisplayName === "Merge target", "live_metadata_changed");
        verify(!history.canUndo && history.canRedo === !!redo, "history_changed");
    }
    function verifyMerged(scene, supported) {
        verify(scene && loader.error === "", "merged_scene_missing");
        verify(scene.modelCount === 2 && scene.haveSupportsModelIds.length === supported,
            "merged_geometry");
        const ids = scene.modelIds.map(String);
        verify(ids.indexOf(existingId) >= 0 && ids[0] !== ids[1], "merged_model_identity");
        liveUnchanged();
        return ids.filter(function(id) { return id !== existingId; })[0];
    }
    function start(handle, callback) {
        verify(handle, "task_missing");
        task = handle;
        handle.returning.connect(callback);
        handle.start();
    }
    function targetLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && target.applyResult(), "target_load");
            verify(factory.duplicateBuildVolume(0) === 1, "duplicate_target");
            factory.switchToBuildVolume(1);
            factory.renameBuildVolume(1, "Merge target");
            history.clear();
            existingId = String(info.scene.modelIds[0]);
            profileId = String(info.activePrintSetting.id);
            phase = 1;
            start(loader.createImportTask(source), sourceLoaded);
            verify(loader.mergedModelsScene() === null, "pending_merge_accepted");
        } catch (error) { fail(error); }
    }
    function sourceLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "source_load");
            verify(loader.mergedModelsScene() === null, "unprepared_merge_accepted");
            verify(loader.sceneWithSupports(info.scene, {}) === null,
                "unprepared_support_replacement_accepted");
            sourceScene = loader.prepareModelsResult()[0];
            verify(sourceScene && sourceScene.modelCount === 1, "source_scene");
            merged = loader.mergedModelsScene();
            const firstId = verifyMerged(merged, 2);
            verify(firstId !== String(sourceScene.modelIds[0]), "source_identity_reused");
            verify(loader.sceneWithSupports(null, {}) === null
                && loader.sceneWithSupports(wrongType, {}) === null, "invalid_scene_accepted");
            const replacements = {};
            replacements[firstId] = wrongType;
            verify(loader.sceneWithSupports(merged, replacements) === null,
                "wrong_support_type_accepted");
            replacements[firstId] = 7;
            verify(loader.sceneWithSupports(merged, replacements) === null,
                "scalar_support_accepted");
            verify(loader.sceneWithSupports(merged,
                {"{11111111-1111-1111-1111-111111111111}": null}) === null,
                "foreign_model_accepted");
            replacements[firstId] = null;
            const duplicate = {};
            duplicate[firstId.replace(/[{}]/g, "")] = null;
            duplicate["{" + firstId.replace(/[{}]/g, "") + "}"] = null;
            verify(loader.sceneWithSupports(merged, duplicate) === null,
                "duplicate_model_accepted");
            const cleared = loader.sceneWithSupports(merged, replacements);
            verify(verifyMerged(cleared, 1) === firstId, "support_edit_changed_identity");
            verify(cleared.haveSupportsModelIds.map(String).indexOf(existingId) >= 0,
                "support_edit_changed_existing_model");
            replacements[firstId] = merged.qml_modelIdToModel(firstId).supports;
            const restored = loader.sceneWithSupports(cleared, replacements);
            verify(verifyMerged(restored, 2) === firstId, "support_restore_changed_identity");
            verify(restored.qml_modelIdToModel(firstId).supports.numContactLocations()
                === replacements[firstId].numContactLocations(), "restored_contacts_changed");
            const unchanged = loader.sceneWithSupports(merged, {});
            verify(unchanged !== merged && verifyMerged(unchanged, 2) === firstId,
                "empty_replacement_snapshot");
            verify(loader.applyPreparedSupports(sourceScene, {}),
                "support_edit_invalidated_source_token");
            const second = loader.mergedModelsScene();
            verify(verifyMerged(second, 2) !== firstId, "merge_identity_reused");
            const clear = {};
            clear[String(sourceScene.modelIds[0])] = null;
            verify(loader.applyPreparedSupports(sourceScene, clear), "clear_source_supports");
            verifyMerged(loader.mergedModelsScene(), 1);
            verify(merged.modelCount === 2 && merged.haveSupportsModelIds.length === 2,
                "earlier_merge_changed");
            loader.discardModelsResult();
            verify(loader.mergedModelsScene() === null, "discarded_merge_accepted");
            verify(loader.sceneWithSupports(merged, {}) === null,
                "discarded_support_replacement_accepted");
            verify(loader.prepareModelsResult().length === 1, "prepare_again");
            verifyMerged(loader.mergedModelsScene(), 2);
            verify(sourceScene.haveSupportsModelIds.length === 1, "source_snapshot_changed");
            phase = 2;
            verify(loader.importModelsResult(), "merge_consumed_source");
            verify(loader.sceneWithSupports(merged, {}) === null,
                "consumed_support_replacement_accepted");
            verify(info.scene.modelCount === 2 && info.scene.haveSupportsModelIds.length === 2,
                "commit_geometry");
            history.undo();
            liveUnchanged(true);
            factory.switchToBuildVolume(0);
            verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 1,
                "inactive_volume_changed");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(loader.mergedModelsScene() === null, "unloaded_merge_accepted");
            verify(loader.sceneWithSupports(info.scene, {}) === null,
                "unloaded_support_replacement_accepted");
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            source = Qt.application.arguments[index + 1];
            start(target.createTask(source), targetLoaded);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
