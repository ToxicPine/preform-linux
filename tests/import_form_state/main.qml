import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as PrintSettings
import PreFormPluginManager 1.0 as Plugins
import SLA.UI 1.0 as SLA
import Task 1.0 as Task
import knobs 1.0 as Knobs

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property SLA.QmlPreserveSupportsState preservation: SLA.QmlPreserveSupportsState {}
    readonly property LibPreForm.QmlImportFORMState backend: LibPreForm.QmlImportFORMState {
        printSettingsRegistry: PrintSettings.Registry
        pluginManager: Plugins.Manager
        projectInfo: check.info
        commandRunner: check.history
        scanToModelMode: check.option("--scan")
        headlessMode: check.option("--headless")
    }
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property string source
    property string profileId
    property string originalIds
    property string importedIds
    property int originalModels
    property int originalSupports
    property int contacts
    property var task
    property var handles: []
    property Knobs.SupportSettingsProvider targetKnobs
    property int pending: 0
    property int phase: 0

    function option(name) { return Qt.application.arguments.indexOf(name) >= 0; }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_form_state",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            interaction: backend.currentInteraction,
            reason: /^[A-Za-z][A-Za-z0-9_]*$/.test(backend.qml_GetErrors())
                ? backend.qml_GetErrors() : "native_error"}));
        Qt.exit(1);
    }
    function ids(scene) { return JSON.stringify(scene.modelIds.map(String).sort()); }
    function untouched() {
        verify(info.scene.modelCount === originalModels && ids(info.scene) === originalIds,
            "live_geometry_changed_before_commit");
        verify(info.scene.haveSupportsModelIds.length === originalSupports,
            "live_supports_changed_before_commit");
        verify(String(info.activePrintSetting.id) === profileId, "target_profile_changed");
        verify(!history.canUndo && !history.canRedo, "history_changed_before_commit");
    }
    function initialLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && initial.applyResult(), "initial_load");
            begin();
        } catch (error) { fail(error); }
    }
    function begin() {
        try {
            if (!option("--same")) {
                const setting = resolver.resolve({machine_type_id: "FORM-4-0",
                    versioned_material_code: "FLGPCL05", layer_thickness_mm: 0.05});
                verify(setting && resolver.error === "" && factory.changePrintSetting(0, setting),
                    "select_target_profile");
            }
            history.clear();
            originalModels = info.scene.modelCount;
            originalSupports = info.scene.haveSupportsModelIds.length;
            originalIds = ids(info.scene);
            profileId = String(info.activePrintSetting.id);
            backend.fileUrl = option("--missing") ? source + ".missing" : source;
            phase = 1;
            backend.qml_StartFORMLoading();
            verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.LoadingFORM
                && backend.qml_IsInProcessingState(), "start_state");
            task = backend.qml_ProcessFORMLoading();
            verify(task && !backend.qml_ProcessFORMLoading(), "read_task_ownership");
            if (option("--cancel-read")) {
                task.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Canceled
                            && backend.currentInteraction === LibPreForm.QmlImportFORMState.Canceled,
                            "read_cancel_state");
                        untouched();
                        backend.qml_Reset();
                        verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.Idle,
                            "read_cancel_reset");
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
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "raw_task_failed");
            phase = 2;
            verify(!backend.qml_IsInProcessingState(), "processing_state_after_read");
            if (option("--missing")) {
                verify(backend.currentInteraction === (option("--headless")
                    ? LibPreForm.QmlImportFORMState.Aborted : LibPreForm.QmlImportFORMState.PromptErrors),
                    "invalid_file_state");
                verify(backend.qml_GetErrors().length > 0, "missing_file_error");
                untouched();
                Qt.exit(0);
                return;
            }
            if (backend.currentInteraction === LibPreForm.QmlImportFORMState.PromptWarnings)
                backend.qml_AcceptWarnings();
            if (option("--same") || option("--scan") || option("--headless") || option("--empty")) {
                completed();
                return;
            }
            verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.PromptMaterialSwitch,
                "support_choice_missing");
            untouched();
            verify(backend.futureScene && backend.futureScene.modelCount === originalModels + 1
                && backend.importedModelIds.length === 1, "future_scene_missing");
            const id = String(backend.importedModelIds[0]);
            contacts = backend.futureScene.qml_modelIdToModel(id).supports.numContactLocations();
            verify(contacts > 0, "future_contact_locations_missing");
            importedIds = JSON.stringify(backend.importedModelIds.map(String).sort());
            if (option("--cancel")) {
                backend.qml_CancelMaterialSwitch();
                verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.Canceled,
                    "cancel_state");
                backend.qml_DeleteImportedSupports();
                untouched();
                backend.qml_Reset();
                verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.Idle
                    && backend.futureScene === null && backend.importedModelIds.length === 0,
                    "reset_state");
                Qt.exit(0);
            } else if (option("--foreign-supports")) {
                const replacements = {};
                replacements[String(info.scene.modelIds[0])] = null;
                backend.qml_ApplyImportedSupports(replacements);
                verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.PromptErrors
                    && backend.qml_GetErrors() === "FormSupportModelNotImported",
                    "foreign_model_supports_accepted");
                untouched();
                Qt.exit(0);
            } else if (option("--change-target")) {
                factory.duplicateBuildVolume(0);
                const count = info.scene.modelCount;
                backend.qml_DeleteImportedSupports();
                verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.PromptErrors
                    && backend.qml_GetErrors() === "FormImportTargetChanged"
                    && info.scene.modelCount === count, "changed_target_overwritten");
                Qt.exit(0);
            } else if (option("--preserve")) {
                preservation.scene = backend.futureScene;
                targetKnobs = resolver.supportKnobs(info.activePrintSetting);
                verify(targetKnobs && resolver.error === "", "target_support_knobs");
                preservation.supportKnobs = targetKnobs;
                preservation.modelIds = backend.importedModelIds;
                handles = preservation.qml_generateSupportsFromContactLocations();
                pending = handles.length;
                verify(pending > 0, "support_tasks_missing");
                for (const handle of handles) handle.returning.connect(function(result) {
                    if (result !== Task.I_Task.Succeeded) { fail("support_task_failed"); return; }
                    if (--pending === 0) Qt.callLater(check.preserved);
                });
                for (const handle of handles) handle.start();
            } else {
                backend.qml_DeleteImportedSupports();
                completed();
            }
        } catch (error) { fail(error); }
    }
    function preserved() {
        try {
            untouched();
            preservation.qml_applyNewSupports();
            backend.qml_ApplyImportedSupports(preservation.modelIdToSupports);
            completed();
        } catch (error) { fail(error); }
    }
    function completed() {
        try {
            phase = 3;
            verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.Finished,
                "import_not_finished");
            verify(info.scene.modelCount === originalModels + 1 && backend.importedModelIds.length === 1,
                "committed_model_count");
            const id = String(backend.importedModelIds[0]);
            verify(info.scene.modelIds.map(String).indexOf(id) >= 0, "committed_model_identity");
            if (importedIds !== "") verify(JSON.stringify(backend.importedModelIds.map(String).sort())
                === importedIds, "support_resolution_changed_identity");
            const supports = info.scene.qml_modelIdToModel(id).supports;
            const supported = option("--same") || option("--preserve") || (option("--empty") && !option("--scan"));
            verify((info.scene.haveSupportsModelIds.map(String).indexOf(id) >= 0) === supported,
                "committed_support_policy");
            if (option("--preserve")) verify(supports.numContactLocations() === contacts,
                "committed_contact_locations");
            const committed = ids(info.scene);
            history.undo();
            verify(info.scene.modelCount === originalModels && ids(info.scene) === originalIds,
                "undo_geometry");
            history.redo();
            verify(ids(info.scene) === committed, "redo_changed_model_identity");
            backend.qml_DeleteImportedSupports();
            verify(ids(info.scene) === committed, "duplicate_resolution_committed");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(backend.currentInteraction === LibPreForm.QmlImportFORMState.Idle
                && !backend.qml_IsInProcessingState(), "initial_state");
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            source = Qt.application.arguments[index + 1];
            if (option("--empty")) begin();
            else {
                task = initial.createTask(source);
                verify(task, "initial_task_missing");
                task.returning.connect(initialLoaded);
                task.start();
            }
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
