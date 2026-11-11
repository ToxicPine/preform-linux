import QtQuick
import QtQuick.Window
import QtQml.StateMachine as SM
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import NativeReloadFixture 1.0

Window {
    id: check
    visible: true
    width: 1200; height: 900
    readonly property var applicationWindow: check
    readonly property ReloadFixture fixture: ReloadFixture {}
    property var originalBackend
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string name: argument("--case")
    readonly property bool original: name.startsWith("original")
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property PreForm.QmlPlaceSupports placement: PreForm.QmlPlaceSupports {}
    readonly property PreForm.QmlImportSTLOBJState backend: PreForm.QmlImportSTLOBJState {}
    property var handles: []
    property var oldScene
    property string oldId
    property real oldVolume
    property real oldSupportedVolume
    property int oldContacts
    property bool repairSeen: false
    property var trace: []

    function argument(key) {
        const index = Qt.application.arguments.indexOf(key);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_reload", name,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, trace,
            oldId, currentIds: info.scene.modelIds.map(String), canUndo: history.canUndo}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === 1 && String(info.scene.modelIds[0]) === oldId
            && info.scene.visibleModelsVolume_withoutSupports_mm3 === oldVolume
            && info.scene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume,
            "reload_changed_live_scene");
        verify(!history.canUndo && !history.canRedo, "reload_added_import_command");
    }
    function start(task, callback) {
        verify(task, "task_missing");
        handles.push(task);
        task.returning.connect(status => {
            try { callback(status); } catch (error) { fail(error); }
        });
        task.start();
    }
    function committed() {
        try {
            verify(info.scene.modelCount === 1 && !info.scene.hasModel(oldId), "replacement_identity");
            const newId = String(info.scene.modelIds[0]);
            const expected = Math.pow(Number(argument("--size")) / 10, 3);
            verify(Math.abs(info.scene.visibleModelsVolume_withoutSupports_mm3 / oldVolume - expected) < 0.0001,
                "replacement_geometry");
            verify(info.scene.haveSupportsModelIds.length === 1
                && info.scene.qml_modelIdToModel(newId).supports.numContactLocations() > 0,
                "replacement_lost_supports");
            verify(oldScene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume
                && oldScene.qml_modelIdToModel(oldId).supports.numContactLocations() === oldContacts,
                "source_snapshot_changed");
            history.undo();
            verify(!history.canUndo && history.canRedo, "replacement_not_one_undo");
            verify(info.scene.hasModel(oldId) && info.scene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume,
                "replacement_undo_changed_original");
            history.redo();
            verify(!history.canRedo && history.canUndo && info.scene.hasModel(newId), "replacement_redo_changed_ids");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function advance() {
        untouched();
        const state = backend.currentInteraction;
        trace.push(state);
        if (backend.qml_IsInProcessingState()) {
            const task = backend.qml_ProcessSTLOBJLoading(info.scene);
            verify(task, "reload_worker_missing");
            handles.push(task);
            if (name === "capture") {
                backend.importForModelReload = false;
                backend.headlessMode = true;
            }
            task.returning.connect(status => {
                try {
                    if (name === "cancel") {
                        verify(status === 2 && backend.currentInteraction === PreForm.QmlImportSTLOBJState.Canceled,
                            "reload_cancel_failed");
                        untouched(); Qt.exit(0); return;
                    }
                    verify(status === 0 || name === "invalid", "reload_worker_failed");
                    advance();
                } catch (error) { fail(error); }
            });
            if (name === "cancel") task.cancel(); else task.start();
            return;
        }
        if (name === "invalid") {
            verify(state === PreForm.QmlImportSTLOBJState.ShowErrors && backend.qml_GetErrors().length > 0
                && backend.qml_getImportedScene() && backend.qml_getImportedScene().modelCount === 0,
                "invalid_reload_kept_geometry");
            untouched(); Qt.exit(0); return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptRepair) {
            repairSeen = true;
            backend.qml_IgnoreBrokenModels(name === "ignore_repair");
            advance(); return;
        }
        verify(state === PreForm.QmlImportSTLOBJState.Finished, "reload_prompt_or_failure");
        if (name === "silent_invalid") {
            verify(backend.qml_getImportedScene().modelCount === 0 && backend.qml_GetErrors().length > 0,
                "silent_reload_failed_processors_not_filtered");
            backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            untouched(); Qt.exit(0); return;
        }
        verify(repairSeen === (name === "repair" || name === "ignore_repair"), "reload_repair_policy");
        const incoming = backend.qml_getImportedScene();
        verify(incoming && incoming.modelCount === 1 && !incoming.hasModel(oldId)
            && incoming.haveSupportsModelIds.length === 0, "reload_scene_not_imported_only");
        if (name !== "ignore_repair") {
            const size = Number(argument("--size"));
            verify(Math.abs(incoming.visibleModelsVolume_withoutSupports_mm3 / oldVolume - Math.pow(size / 10, 3)) < 0.0001,
                "reload_rescaled_geometry");
        }
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        untouched();
        if (["small", "large", "repair", "ignore_repair"].indexOf(name) >= 0) { Qt.exit(0); return; }
        const settings = resolver.supportKnobs(info.activePrintSetting);
        start(placement.qml_createTask(info.scene, incoming, [oldId], settings), status => {
            untouched();
            verify(status === 0 && placement.qml_getError() === "" && placement.qml_getWarning() === "",
                "reload_support_placement_failed");
            verify(commands.pushScene(placement.qml_getResultScene(), "Replace model"), "reload_replacement_commit_failed");
            committed();
        });
    }
    function observeOriginal() {
        originalBackend = fixture.backend(reload);
        verify(originalBackend, "original_backend_missing");
        originalBackend.interactionChanged.connect(() => trace.push({interaction: originalBackend.currentInteraction}));
        for (const state of fixture.states(reload)) {
            if (state.stateName === "importFile") {
                state.returnSucceeded.connect(() => trace.push({event: "import_succeeded"}));
                state.returnAborted.connect(() => trace.push({event: "import_aborted"}));
            }
            state.entered.connect(() => {
                try {
                    if (state.stateName === "placeSupports") untouched();
                    trace.push({phase: state.stateName, tasks: state.tasks ? state.tasks.length : -1,
                        returnStatus: state.returnStatus,
                        interaction: originalBackend.currentInteraction});
                    for (const task of state.tasks || []) task.returning.connect(status => {
                        try {
                            trace.push({phase: state.stateName, status, type: typeof status});
                            verify(status === 0, "original_native_task_failed");
                        } catch (error) { fail(error); }
                    });
                } catch (error) { fail(error); }
            });
        }
        machine.start();
    }
    SM.StateMachine {
        id: machine
        initialState: reload
        PreForm.ModelReloadState {
            id: reload
            replaceFromVisibleSelected: false
            modelIdsToReplace: [check.oldId]
            fileUrls: [check.argument("--source-url")]
            silent: check.name === "original_silent"
            onReturnSucceeded: check.committed()
            onReturnFailed: check.fail("original_reload_failed")
            onReturnCanceled: check.fail("original_reload_canceled")
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            start(initial.createTask(argument("--target-form")), status => {
                verify(status === 0 && initial.applyResult(), "initial_project_failed");
                history.clear();
                oldScene = info.scene; oldId = String(oldScene.modelIds[0]);
                oldVolume = oldScene.visibleModelsVolume_withoutSupports_mm3;
                oldSupportedVolume = oldScene.visibleModelsVolume_withSupports_mm3;
                oldContacts = oldScene.qml_modelIdToModel(oldId).supports.numContactLocations();
                verify(info.scene.modelCount === 1 && oldContacts > 0, "supported_fixture_missing");
                if (original) observeOriginal();
                else {
                    backend.fileUrls = name === "silent_mixed"
                        ? [argument("--source-url"), argument("--invalid-url")] : [argument("--source-url")];
                    backend.importForModelReload = true;
                    backend.silentModelReload = name.startsWith("silent");
                    backend.qml_StartSTLOBJLoading(10, 5);
                    advance();
                }
            });
        } catch (error) { fail(error); }
    })
}
