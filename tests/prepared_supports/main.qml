import QtQml
import LibPreForm.Native 1.0 as Native
import SLA.UI 1.0 as SLA
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectLoader control: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property SLA.QmlPreserveSupportsState backend: SLA.QmlPreserveSupportsState {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property QtObject wrongType: QtObject {}
    property var task
    property var controlTask
    property var targetProfile
    readonly property bool retarget: Qt.application.arguments.indexOf("--retarget") >= 0
    property var snapshots
    property var handles: []
    property var targetKnobs
    property var sourceSupports
    property var generatedSupports
    property string modelId
    property int contacts
    property int pending: 0
    property int phase: 0
    property string source

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "prepared_supports",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            models: info.scene.modelCount, supportedModels: info.scene.haveSupportsModelIds.length}));
        Qt.exit(1);
    }
    function map(value, id) {
        const result = {};
        result[id === undefined ? modelId : id] = value;
        return result;
    }
    function verifyLiveEmpty() {
        verify(info.scene.modelCount === 0 && !history.canUndo, "pending_changed_live_project");
    }
    function fresh() {
        const result = loader.prepareModelsResult();
        verify(result.length === 1 && loader.error === "", "prepare_scene");
        return result;
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "raw_load_failed");
            phase = 1;
            snapshots = fresh();
            verify(snapshots[0].modelCount === 1 && snapshots[0].haveSupportsModelIds.length === 1, "source_geometry");
            modelId = String(snapshots[0].haveSupportsModelIds[0]);
            sourceSupports = snapshots[0].qml_modelIdToModel(modelId).supports;
            contacts = sourceSupports.numContactLocations();
            verify(contacts > 0 && sourceSupports.hasRaft, "source_contacts");
            verify(!loader.applyPreparedSupports(info.scene, map(sourceSupports)), "foreign_scene_accepted");
            verify(!loader.applyPreparedSupports(snapshots[0], map(wrongType)), "wrong_support_type_accepted");
            verify(!loader.applyPreparedSupports(snapshots[0], map(7)), "scalar_support_accepted");
            verify(!loader.applyPreparedSupports(snapshots[0], map(sourceSupports, "{11111111-1111-1111-1111-111111111111}")), "foreign_model_accepted");
            const nakedId = modelId.replace(/[{}]/g, "");
            const duplicate = map(sourceSupports, "{" + nakedId + "}");
            duplicate[nakedId] = sourceSupports;
            verify(!loader.applyPreparedSupports(snapshots[0], duplicate), "duplicate_model_accepted");
            verify(loader.applyPreparedSupports(snapshots[0], map(null)), "clear_pending_supports");
            verify(!loader.applyPreparedSupports(snapshots[0], map(sourceSupports)), "stale_scene_accepted");
            verify(snapshots[0].haveSupportsModelIds.length === 1, "snapshot_changed");
            snapshots = fresh();
            verify(snapshots[0].haveSupportsModelIds.length === 0, "pending_supports_not_cleared");
            verify(!loader.importResult(), "edited_context_imported_as_raw");
            verifyLiveEmpty();
            loader.discardModelsResult();
            verify(!loader.applyPreparedSupports(snapshots[0], map(sourceSupports)), "discarded_scene_accepted");
            snapshots = fresh();
            verify(snapshots[0].haveSupportsModelIds.length === 1, "discard_did_not_restore_source");
            const profiles = loader.embeddedProfiles();
            verify(profiles.length === 1, "embedded_profiles");
            targetProfile = retarget ? resolver.resolve({machine_type_id: "FORM-4-0",
                versioned_material_code: "FLGPCL05", layer_thickness_mm: 0.05}) : profiles[0];
            verify(targetProfile && resolver.error === "", "resolve_target_print_setting");
            verify(factory.changePrintSetting(0, targetProfile), "target_print_setting");
            history.clear();
            verify(loader.replaceEmbeddedProfile(profiles[0].id, profiles[0]), "profile_replacement");
            verify(!loader.applyPreparedSupports(snapshots[0], map(sourceSupports)), "old_profile_scene_accepted");
            snapshots = fresh();
            const matches = loader.preparedSupportSettingsMatch();
            verify(matches.length === 1 && matches[0] === !retarget, "native_material_comparison");
            if (retarget) {
                verify(!loader.retargetModelsResult(null) && !loader.retargetModelsResult(wrongType), "invalid_target_accepted");
                verify(loader.applyPreparedSupports(snapshots[0], {}), "invalid_target_changed_pending_context");
                verify(loader.retargetModelsResult(targetProfile), "retarget_pending_context");
                verify(!loader.applyPreparedSupports(snapshots[0], {}), "old_target_scene_accepted");
                snapshots = fresh();
                verify(loader.preparedSupportSettingsMatch()[0] === true, "retarget_settings_mismatch");
                verify(snapshots[0].haveSupportsModelIds.length === 1
                    && snapshots[0].qml_modelIdToModel(modelId).supports.numContactLocations() === contacts, "retarget_lost_contact_locations");
                verify(loader.embeddedProfiles()[0].versionedMaterialCode === "FLGPBK05", "retarget_changed_source_profile");
                controlTask = control.createImportTask(source);
                verify(controlTask, "control_task_missing");
                controlTask.returning.connect(controlLoaded);
                controlTask.start();
            } else generate();
        } catch (error) { fail(error); }
    }
    function controlLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && control.importModelsResult(), "control_import_failed");
            verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 0, "incompatible_control_kept_supports");
            history.undo();
            history.clear();
            verifyLiveEmpty();
            generate();
        } catch (error) { fail(error); }
    }
    function generate() {
        try {
            const setting = info.activePrintSetting;
            const resolved = resolver.resolveSupportOverrides(setting,
                {raft_type: "FULL_RAFT", density: 1.2, touchpoint_size_mm: 0.7});
            verify(resolver.error === "", "resolve_knobs");
            targetKnobs = resolver.applySupportOverrides(resolver.supportKnobs(setting), resolved, false);
            verify(targetKnobs && resolver.error === "", "support_knobs");
            backend.scene = snapshots[0];
            backend.supportKnobs = targetKnobs;
            backend.modelIds = snapshots[0].haveSupportsModelIds;
            handles = backend.qml_generateSupportsFromContactLocations();
            pending = handles.length;
            verify(pending > 0, "support_tasks_missing");
            phase = 2;
            for (const handle of handles) handle.returning.connect(function(status) {
                if (status !== Task.I_Task.Succeeded) { fail("support_task_failed"); return; }
                if (--pending === 0) Qt.callLater(check.apply);
            });
            for (const handle of handles) handle.start();
        } catch (error) { fail(error); }
    }
    function apply() {
        try {
            phase = 3;
            backend.qml_applyNewSupports();
            generatedSupports = backend.modelIdToSupports[modelId];
            verify(generatedSupports && generatedSupports.numContactLocations() === contacts, "generated_contacts");
            verify(loader.applyPreparedSupports(snapshots[0], backend.modelIdToSupports), "apply_generated_supports");
            verifyLiveEmpty();
            snapshots = fresh();
            verify(snapshots[0].haveSupportsModelIds.length === 1, "prepared_generated_supports");
            const preparedVolume = snapshots[0].visibleModelsVolume_withSupports_mm3;
            verify(loader.importModelsResult(), "commit_pending_import");
            verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 1, "committed_geometry");
            const imported = info.scene.qml_modelIdToModel(info.scene.haveSupportsModelIds[0]).supports;
            verify(imported.numContactLocations() === contacts && imported.hasRaft, "committed_supports");
            verify(Math.abs(info.scene.visibleModelsVolume_withSupports_mm3 - preparedVolume) < 0.000001, "committed_wrong_geometry");
            verify(!loader.applyPreparedSupports(snapshots[0], map(sourceSupports)), "committed_scene_accepted");
            verify(!loader.importModelsResult() && loader.prepareModelsResult().length === 0, "consumed_result_reused");
            verify(loader.preparedSupportSettingsMatch().length === 0, "consumed_settings_compared");
            history.undo();
            verify(info.scene.modelCount === 0, "undo_import");
            history.redo();
            verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 1, "redo_import");
            verify(sourceSupports.numContactLocations() === contacts && sourceSupports.hasRaft, "source_supports_changed");
            verify(String(info.activePrintSetting.id) === String(targetProfile.id), "target_profile_changed");
            phase = 4;
            task.returning.disconnect(loaded);
            task = loader.createImportTask(source);
            verify(task, "second_raw_task_missing");
            task.returning.connect(commitCleared);
            task.start();
        } catch (error) { fail(error); }
    }
    function commitCleared(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "second_raw_load_failed");
            snapshots = fresh();
            verify(loader.applyPreparedSupports(snapshots[0], map(null)), "clear_second_import");
            if (retarget) {
                verify(loader.preparedSupportSettingsMatch()[0] === false, "second_source_settings_changed");
                verify(loader.retargetModelsResult(targetProfile), "retarget_second_import");
                verify(loader.preparedSupportSettingsMatch()[0] === true, "second_retarget_settings_mismatch");
                snapshots = fresh();
                verify(snapshots[0].haveSupportsModelIds.length === 0, "retarget_lost_pending_changes");
            }
            verify(loader.importModelsResult(), "commit_cleared_import");
            verify(info.scene.modelCount === 2 && info.scene.haveSupportsModelIds.length === 1, "cleared_geometry");
            history.undo();
            verify(info.scene.modelCount === 1 && info.scene.haveSupportsModelIds.length === 1, "undo_cleared_import");
            history.redo();
            verify(info.scene.modelCount === 2 && info.scene.haveSupportsModelIds.length === 1, "redo_cleared_import");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(loader.prepareModelsResult().length === 0, "unloaded_context_accepted");
            verify(!loader.retargetModelsResult(info.activePrintSetting)
                && loader.preparedSupportSettingsMatch().length === 0, "unloaded_retarget_accepted");
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            history.clear();
            source = Qt.application.arguments[index + 1];
            task = loader.createImportTask(source);
            verify(task, "raw_task_missing");
            verify(loader.prepareModelsResult().length === 0, "pending_context_accepted");
            verify(!loader.retargetModelsResult(info.activePrintSetting)
                && loader.preparedSupportSettingsMatch().length === 0, "pending_retarget_accepted");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
