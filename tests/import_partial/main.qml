import QtQuick
import QtQuick.Window
import QtQml.StateMachine as SM
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import NativePartialImportFixture 1.0

Window {
    id: check
    visible: true
    width: 1200; height: 900
    readonly property var applicationWindow: check
    readonly property PartialImportFixture fixture: PartialImportFixture {}
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string name: argument("--case")
    readonly property bool original: name.startsWith("original_")
    readonly property string mode: name.replace(/^original_/, "")
    readonly property bool reloadMode: mode === "reload" || mode === "silent_reload"
    readonly property bool allInvalid: mode.startsWith("all_invalid")
    readonly property bool grouping: mode.endsWith("_group")
    readonly property PreForm.QmlImportSTLOBJState direct: PreForm.QmlImportSTLOBJState {}
    readonly property Native.ProjectItemModel tree: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var backend
    property var handles: []
    property var oldScene
    property var baselineIds: []
    property var baseline: []
    property var baselineSupports: []
    property real oldSupportedVolume
    property int oldContacts
    property bool repairSeen: false
    property bool smallSeen: false
    property bool largeSeen: false
    property bool acknowledged: false
    property var trace: []
    function argument(key) {
        const index = Qt.application.arguments.indexOf(key);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function ids(scene) { return scene.modelIds.map(String).sort(); }
    function snapshot(scene, selected) {
        const rows = selected ? fixture.snapshot(scene, selected) : fixture.snapshot(scene);
        return rows.sort((a, b) => String(a.id).localeCompare(String(b.id)));
    }
    function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_partial", name,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            interaction: backend ? backend.currentInteraction : -1, trace}));
        Qt.exit(1);
    }
    function baselineGeometry() {
        verify(same(snapshot(info.scene, baselineIds), baseline), "original_native_models_changed");
        verify(same(info.scene.haveSupportsModelIds.map(String).sort(), baselineSupports), "original_support_ids_changed");
        verify(info.scene.qml_modelIdToModel(baselineIds[0]).supports.numContactLocations() === oldContacts,
            "original_support_contacts_changed");
        verify(oldScene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume
            && same(snapshot(oldScene), baseline), "source_snapshot_changed");
    }
    function untouched() {
        verify(same(ids(info.scene), baselineIds), "live_models_changed_before_acknowledgement");
        baselineGeometry();
        verify(!history.canUndo && !history.canRedo, "history_changed_before_acknowledgement");
    }
    function group() {
        const volume = tree.index(0, 0);
        for (let row = 0; row < tree.rowCount(volume); ++row) {
            const value = tree.data(tree.index(row, 0, volume), 258);
            if (value.name === "Valid imports") return value;
        }
        return null;
    }
    function completed(replaced) {
        try {
            if (original && mode !== "headless") verify(acknowledged || mode === "silent_reload", "original_error_dialog_skipped");
            if (reloadMode && !replaced) { untouched(); Qt.exit(0); return; }
            if (allInvalid) {
                untouched();
                verify(!group(), "empty_import_created_group");
                if (!original) verify(same(ids(backend.qml_getImportedScene()), baselineIds), "empty_commit_cache_not_target");
                Qt.exit(0); return;
            }
            const grouped = grouping ? group() : null;
            const added = ids(info.scene).filter(id => baselineIds.indexOf(id) < 0 && (!grouped || id !== String(grouped.modelId)));
            verify(added.length === 1 && history.canUndo && !history.canRedo, "valid_subset_not_one_command");
            const rows = snapshot(info.scene, added);
            const size = Number(argument("--size"));
            verify(rows.length === 1 && Math.abs(rows[0].volume - Math.pow(size, 3) / 6) < Math.pow(size, 3) * 0.0001,
                "valid_subset_geometry_changed");
            if (replaced) {
                verify(info.scene.modelCount === 1 && !info.scene.hasModel(baselineIds[0])
                    && info.scene.qml_modelIdToModel(added[0]).supports.numContactLocations() > 0, "reload_supports_not_replaced");
            } else {
                baselineGeometry();
                verify(info.scene.modelCount === baselineIds.length + 1 + (grouping ? 1 : 0), "failed_model_not_filtered");
                verify(!grouping || grouped && same(grouped.subTreeModelIds.map(String).sort(), added), "group_contains_failed_or_old_models");
                if (!original) {
                    const cached = backend.qml_getImportedScene();
                    verify(same(ids(cached), ids(info.scene)) && same(snapshot(cached, added), rows), "commit_cache_not_final_scene");
                    backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
                }
            }
            const committedIds = ids(info.scene), committed = snapshot(info.scene, added);
            history.undo();
            verify(same(ids(info.scene), baselineIds) && !history.canUndo && history.canRedo, "partial_import_not_one_undo");
            baselineGeometry();
            history.redo();
            verify(same(ids(info.scene), committedIds) && same(snapshot(info.scene, added), committed)
                && history.canUndo && !history.canRedo, "partial_import_redo_changed_models");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function advance() {
        untouched();
        const state = backend.currentInteraction;
        trace.push(state);
        if (backend.qml_IsInProcessingState()) {
            const task = backend.qml_ProcessSTLOBJLoading(info.scene);
            verify(task, "partial_worker_missing"); handles.push(task);
            task.returning.connect(status => {
                try { verify(status === 0, "partial_worker_failed"); advance(); }
                catch (error) { fail(error); }
            });
            task.start(); return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptRepair) {
            repairSeen = true; backend.qml_IgnoreBrokenModels(false); advance(); return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptTooSmall) {
            smallSeen = true; backend.qml_ScaleTooSmallModels(false); advance(); return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptTooBig) {
            largeSeen = true; backend.qml_ScaleTooBigModels(false); advance(); return;
        }
        verify(state === (mode === "headless" ? PreForm.QmlImportSTLOBJState.Aborted
            : mode === "silent_reload" ? PreForm.QmlImportSTLOBJState.Finished
            : PreForm.QmlImportSTLOBJState.ShowErrors), "partial_error_policy");
        verify(backend.qml_GetErrors().length > 0, "partial_errors_lost");
        const incoming = backend.qml_getImportedScene();
        verify(incoming && incoming.modelCount === (allInvalid ? 0 : 1), "incoming_failed_model_not_filtered");
        verify(ids(incoming).every(id => baselineIds.indexOf(id) < 0), "incoming_contains_target_models");
        verify(repairSeen === (mode === "partial_repair") && smallSeen === (mode === "partial_small")
            && largeSeen === (mode === "partial_large"), "valid_subset_processing_skipped");
        if (mode === "reset") {
            backend.qml_Reset(); backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            verify(!backend.qml_getImportedScene(), "reset_kept_partial_scene"); untouched(); Qt.exit(0); return;
        }
        if (mode === "change_target") {
            verify(commands.duplicateBuildVolume(0), "target_change_failed");
            const changed = ids(info.scene);
            backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            verify(same(ids(info.scene), changed), "stale_partial_commit_overwrote_target");
            history.undo();
            verify(same(ids(info.scene), baselineIds) && !history.canUndo && history.canRedo,
                "rejected_commit_added_command");
            baselineGeometry(); Qt.exit(0); return;
        }
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        completed(false);
    }
    SM.StateMachine {
        id: machine
        initialState: check.reloadMode ? reload : importer
        PreForm.ImportSTLOBJState {
            id: importer
            headlessMode: check.mode === "headless"
            shouldGroupImportedModels: check.grouping
            importedModelsGroupName: "Valid imports"
            fileUrls: [check.argument("--invalid-url"), check.argument("--valid-url")]
            onReturnSucceeded: check.fail("unexpected_original_success")
            onReturnAborted: check.completed(false)
        }
        PreForm.ModelReloadState {
            id: reload
            replaceFromVisibleSelected: false
            modelIdsToReplace: check.baselineIds
            fileUrls: [check.argument("--invalid-url"), check.argument("--valid-url")]
            silent: check.mode === "silent_reload"
            onReturnSucceeded: check.completed(true)
            onReturnFailed: check.fail("original_reload_failed")
            onReturnCanceled: {
                try { check.verify(check.mode === "reload" && check.acknowledged, "unexpected_reload_cancel");
                    check.completed(false); } catch (error) { check.fail(error); }
            }
        }
    }
    Timer {
        interval: 20; repeat: true; running: check.original
        onTriggered: {
            try {
                const dialog = check.reloadMode ? reload.view : importer.view;
                if (!dialog || dialog.testAutomationBaseName !== "TA_ImportErrorDialog" || check.acknowledged) return;
                check.untouched();
                check.verify(check.backend.qml_GetErrors().length > 0, "original_error_text_lost");
                check.verify(dialog.rightFooterButtons.length === 1 && dialog.rightFooterButtons[0].text === "OK",
                    "original_error_dialog_button");
                dialog.parent = check.contentItem; dialog.width = check.width; dialog.height = check.height;
                check.acknowledged = true;
                if (check.mode === "close_dialog") dialog.rejected();
                else dialog.rightFooterButtons[0].clicked();
            } catch (error) { check.fail(error); }
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const task = initial.createTask(argument("--target-form"));
            verify(task, "initial_task_missing"); handles.push(task);
            task.returning.connect(status => {
                try {
                    verify(status === 0 && initial.applyResult(), "initial_project_failed");
                    history.clear(); oldScene = info.scene; baselineIds = ids(oldScene);
                    baseline = snapshot(oldScene); baselineSupports = oldScene.haveSupportsModelIds.map(String).sort();
                    oldSupportedVolume = oldScene.visibleModelsVolume_withSupports_mm3;
                    oldContacts = oldScene.qml_modelIdToModel(baselineIds[0]).supports.numContactLocations();
                    verify(baselineIds.length === 1 && baseline.length === 1 && oldContacts > 0, "supported_fixture_missing");
                    if (original) {
                        backend = fixture.backend(reloadMode ? reload : importer);
                        verify(backend, "original_backend_missing"); machine.start();
                    } else {
                        backend = direct;
                        backend.fileUrls = [argument("--invalid-url"), argument("--valid-url")];
                        backend.headlessMode = mode === "headless";
                        backend.importForModelReload = reloadMode;
                        backend.silentModelReload = mode === "silent_reload";
                        backend.shouldGroupImportedModels = grouping;
                        backend.importedModelsGroupName = "Valid imports";
                        backend.qml_StartSTLOBJLoading(10, 5); advance();
                    }
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    })
}
