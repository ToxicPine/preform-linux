import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property LibPreForm.QmlImportSTLOBJState backend: LibPreForm.QmlImportSTLOBJState {
        headlessMode: check.argument("--case") === "headless"
        shouldGroupImportedModels: check.argument("--case").endsWith("group")
        importedModelsGroupName: check.argument("--case").endsWith("empty_group") ? "" : "Imported Set α"
    }
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property Native.ProjectItemModel modelTree: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var handles: []
    property string baselineIds
    property string baselineSupports
    property string importedIds
    property int baselineCount
    property int phase: 0
    property int workers: 0
    property bool repairSeen: false
    property bool smallSeen: false
    property bool largeSeen: false
    property bool canceledWhileRunning: false
    readonly property int expectedAdded: argument("--second-url") ? 2 : 1

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function ids(scene) { return JSON.stringify(scene.modelIds.map(String).sort()); }
    function groupRecord() {
        const volume = modelTree.index(0, 0);
        for (let row = 0; row < modelTree.rowCount(volume); ++row) {
            const item = modelTree.data(modelTree.index(row, 0, volume), 258);
            if (item.name === "Imported Set α") return item;
        }
        return null;
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_stl_state",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            interaction: backend.currentInteraction, workers: workers,
            hasErrors: backend.qml_GetErrors().length > 0}));
        Qt.exit(1);
    }
    function untouched() {
        verify(ids(info.scene) === baselineIds && info.scene.modelCount === baselineCount,
            "live_geometry_changed_before_commit");
        verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
            "live_supports_changed_before_commit");
        verify(!history.canUndo && !history.canRedo, "history_changed_before_commit");
    }
    function advance() {
        try {
            const name = argument("--case").replace(/^multiple_/, "");
            const state = backend.currentInteraction;
            phase = state;
            untouched();
            if (backend.qml_IsInProcessingState()) {
                const handle = backend.qml_ProcessSTLOBJLoading(info.scene);
                verify(handle && !backend.qml_ProcessSTLOBJLoading(info.scene), "task_ownership");
                handles.push(handle);
                workers++;
                const cancel = (name === "cancel_read" && state === LibPreForm.QmlImportSTLOBJState.LoadingSTLOBJ)
                    || (name === "cancel_running" && state === LibPreForm.QmlImportSTLOBJState.LoadingSTLOBJ)
                    || (name === "cancel_postprocess" && state === LibPreForm.QmlImportSTLOBJState.PostProcessingSTLOBJ);
                handle.returning.connect(function(status) {
                    try {
                        verify(status === (cancel ? Task.I_Task.Canceled : Task.I_Task.Succeeded),
                            "worker_status");
                        if (cancel) {
                            verify(name !== "cancel_running" || canceledWhileRunning,
                                "running_cancellation_not_requested");
                            verify(backend.currentInteraction === LibPreForm.QmlImportSTLOBJState.Canceled,
                                "cancel_state");
                            untouched();
                            backend.qml_Reset();
                            verify(backend.currentInteraction === LibPreForm.QmlImportSTLOBJState.Idle,
                                "cancel_reset");
                            Qt.exit(0);
                        } else advance();
                    } catch (error) { fail(error); }
                });
                if (cancel && name !== "cancel_running") handle.cancel();
                else {
                    if (name === "cancel_running") handle.progressChanged.connect(() => {
                        if (!canceledWhileRunning && handle.progress > 0) {
                            canceledWhileRunning = true;
                            handle.cancel();
                        }
                    });
                    handle.start();
                }
                return;
            }
            if (name === "invalid") {
                const validCount = expectedAdded - 1;
                verify(state === LibPreForm.QmlImportSTLOBJState.ShowErrors
                    && backend.qml_GetErrors().length > 0 && backend.qml_getImportedScene()
                    && backend.qml_getImportedScene().modelCount === validCount, "invalid_file_state");
                backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
                verify(backend.qml_getImportedScene().modelCount === baselineCount + validCount,
                    "error_commit_cache_not_final_scene");
                if (!validCount) untouched();
                else {
                    const committedIds = ids(info.scene);
                    const added = info.scene.modelIds.map(String).filter(id => JSON.parse(baselineIds).indexOf(id) < 0);
                    verify(added.length === 1 && info.scene.modelCount === baselineCount + 1
                        && history.canUndo && !history.canRedo, "valid_subset_not_imported");
                    verify(String(info.scene.qml_modelIdToModel(added[0]).name).endsWith("tetrahedron.obj"),
                        "invalid_file_kept_instead_of_valid_subset");
                    verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                        "partial_import_changed_supports");
                    history.undo();
                    verify(ids(info.scene) === baselineIds && !history.canUndo && history.canRedo,
                        "partial_import_not_one_undo");
                    history.redo();
                    verify(ids(info.scene) === committedIds && history.canUndo && !history.canRedo,
                        "partial_import_redo_changed_ids");
                }
                Qt.exit(0);
                return;
            }
            if (state === LibPreForm.QmlImportSTLOBJState.PromptRepair) {
                verify(!repairSeen, "repeated_repair_prompt");
                repairSeen = true;
                backend.qml_IgnoreBrokenModels(name === "ignore_repair");
                advance();
                return;
            }
            if (state === LibPreForm.QmlImportSTLOBJState.PromptTooSmall) {
                verify(name.startsWith("small_") && !smallSeen, "unexpected_size_prompt");
                smallSeen = true;
                backend.qml_ScaleTooSmallModels(name === "small_inches");
                advance();
                return;
            }
            if (state === LibPreForm.QmlImportSTLOBJState.PromptTooBig) {
                verify(name.startsWith("large_") && !largeSeen, "unexpected_fit_prompt");
                largeSeen = true;
                backend.qml_ScaleTooBigModels(name === "large_fit");
                advance();
                return;
            }
            verify(state === LibPreForm.QmlImportSTLOBJState.Finished
                || state === LibPreForm.QmlImportSTLOBJState.ShowWarnings, "final_state");
            verify(repairSeen === (name === "repair" || name === "ignore_repair"), "repair_decision");
            verify(smallSeen === name.startsWith("small_"), "size_decision");
            verify(largeSeen === name.startsWith("large_"), "fit_decision");
            const future = backend.qml_getImportedScene();
            verify(future && future.modelCount === expectedAdded, "future_scene_missing");
            const added = future.modelIds.map(String).filter(id => info.scene.modelIds.map(String).indexOf(id) < 0);
            verify(added.length === expectedAdded, "imported_identity");
            if (expectedAdded === 2) {
                const paths = added.map(id => future.qml_modelIdToModel(id).name);
                verify(paths.some(path => String(path).endsWith("tetrahedron-λ.stl"))
                    || name === "repair", "first_file_metadata");
                verify(paths.some(path => String(path).endsWith("tetrahedron.obj")), "second_file_metadata");
            }
            const scale = future.qml_modelIdToModel(added[0]).pose.scaleToMM;
            if (name === "large_fit") verify(scale > 0 && scale < 1, "model_not_shrunk");
            else verify(Math.abs(scale - (name === "small_inches" ? 25.4 : 1)) < 0.000001,
                "imported_units");
            if (name === "reset") {
                backend.qml_Reset();
                verify(backend.currentInteraction === LibPreForm.QmlImportSTLOBJState.Idle
                    && !backend.qml_getImportedScene(), "reset_state");
                untouched();
                Qt.exit(0);
                return;
            }
            if (name === "change_target") {
                verify(factory.duplicateBuildVolume(0), "change_target");
                const changed = ids(info.scene);
                backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
                verify(backend.currentInteraction === LibPreForm.QmlImportSTLOBJState.ShowErrors
                    && ids(info.scene) === changed, "changed_target_overwritten");
                Qt.exit(0);
                return;
            }
            backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            verify(history.canUndo, "commit");
            importedIds = ids(info.scene);
            backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            verify(ids(info.scene) === importedIds, "idempotent_commit");
            const grouped = name === "group" ? groupRecord() : null;
            const committed = info.scene.modelIds.map(String).filter(id => JSON.parse(baselineIds).indexOf(id) < 0
                && (!grouped || id !== String(grouped.modelId)));
            verify(committed.length === expectedAdded, "committed_model_count");
            if (name === "empty_group") verify(!groupRecord(), "empty_group_created");
            if (name === "group") verify(grouped && grouped.type === 1
                && grouped.numChildren === expectedAdded
                && JSON.stringify(grouped.subTreeModelIds.map(String).sort()) === JSON.stringify(committed.sort()),
                "import_group_contents");
            const groupId = grouped ? String(grouped.modelId) : "";
            verify(ids(info.scene) === importedIds, "committed_model_identities");
            history.undo();
            verify(ids(info.scene) === baselineIds && !history.canUndo && history.canRedo,
                "undo_import");
            verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                "undo_supports");
            if (name === "group") verify(!groupRecord(), "group_not_undone_with_import");
            history.redo();
            verify(ids(info.scene) === importedIds && history.canUndo && !history.canRedo,
                "redo_import");
            if (name === "group") verify(groupRecord()
                && String(groupRecord().modelId) === groupId, "redo_group_identity");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function begin() {
        history.clear();
        baselineIds = ids(info.scene);
        baselineCount = info.scene.modelCount;
        baselineSupports = JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort());
        backend.fileUrls = argument("--second-url")
            ? [argument("--source-url"), argument("--second-url")]
            : [argument("--source-url")];
        verify(backend.fileUrls.length === expectedAdded, "file_urls_property");
        backend.qml_StartSTLOBJLoading(10, 5);
        verify(backend.currentInteraction === LibPreForm.QmlImportSTLOBJState.LoadingSTLOBJ,
            "start_state");
        advance();
    }
    onTriggered: {
        try {
            if (!argument("--target-form")) begin();
            else {
                const handle = initial.createTask(argument("--target-form"));
                verify(handle, "target_task");
                handles.push(handle);
                handle.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Succeeded && initial.applyResult(), "target_load");
                        begin();
                    } catch (error) { fail(error); }
                });
                handle.start();
            }
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
