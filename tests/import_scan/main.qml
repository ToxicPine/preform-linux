import QtQuick
import QtQuick.Window
import QtQml.StateMachine as SM
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import NativeScanImportFixture 1.0

Window {
    id: check
    visible: true
    width: 1200; height: 900
    readonly property var applicationWindow: check
    readonly property ScanImportFixture fixture: ScanImportFixture {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string name: argument("--case")
    readonly property string mode: name.replace(/^original_/, "")
    readonly property bool original: name.startsWith("original_")
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property PreForm.QmlImportSTLOBJState backend: PreForm.QmlImportSTLOBJState {}
    property var handles: []
    property string baselineIds
    property string baselineSupports
    property real baselineVolume
    property var trace: []
    property bool sizeSeen: false
    function argument(key) {
        const index = Qt.application.arguments.indexOf(key);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function ids(scene) { return JSON.stringify(scene.modelIds.map(String).sort()); }
    function supports(scene) { return JSON.stringify(scene.haveSupportsModelIds.map(String).sort()); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_scan", name,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, trace,
            baselineVolume, volume: fixture.rawVolume(info.scene),
            size: Number(argument("--size"))}));
        Qt.exit(1);
    }
    function untouched() {
        verify(ids(info.scene) === baselineIds && supports(info.scene) === baselineSupports
            && fixture.rawVolume(info.scene) === baselineVolume,
            "scan_changed_live_scene");
        verify(!history.canUndo && !history.canRedo, "scan_changed_history");
    }
    function urls() {
        return mode === "mixed" ? [argument("--source-url"), argument("--invalid-url")]
            : [argument("--source-url")];
    }
    function succeeded() {
        try {
            if (mode === "invalid") { untouched(); Qt.exit(0); return; }
            verify(info.scene.modelCount === JSON.parse(baselineIds).length + 1 && history.canUndo,
                "scan_import_count");
            verify(supports(info.scene) === baselineSupports, "scan_changed_existing_supports");
            // With the base face absent, the SDK integrates half the closed
            // tetrahedron's volume about its bounds center. Repair would close
            // that face and double this value; scan must leave it open.
            const expected = mode === "multibody" ? 16000
                : Math.pow(Number(argument("--size")), 3) / (mode === "open" ? 12 : 6);
            verify(Math.abs(fixture.rawVolume(info.scene) - baselineVolume - expected)
                < expected * 0.0001, "scan_geometry_or_units_changed");
            const committedIds = ids(info.scene);
            history.undo();
            verify(ids(info.scene) === baselineIds && supports(info.scene) === baselineSupports
                && !history.canUndo && history.canRedo, "scan_not_one_undo");
            history.redo();
            verify(ids(info.scene) === committedIds && history.canUndo && !history.canRedo,
                "scan_redo_changed_ids");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function advance() {
        untouched();
        const state = backend.currentInteraction;
        trace.push(state);
        verify(state !== PreForm.QmlImportSTLOBJState.LoadingMultiModelMetadata
            && state !== PreForm.QmlImportSTLOBJState.PromptMultiModel
            && state !== PreForm.QmlImportSTLOBJState.PromptRepair
            && state !== PreForm.QmlImportSTLOBJState.RepairingSTLOBJ, "scan_repair_or_metadata_not_bypassed");
        if (backend.qml_IsInProcessingState()) {
            const task = backend.qml_ProcessSTLOBJLoading(info.scene);
            verify(task, "scan_worker_missing"); handles.push(task);
            task.returning.connect(status => {
                try {
                    if (mode === "cancel") {
                        verify(status === 2 && backend.currentInteraction === PreForm.QmlImportSTLOBJState.Canceled,
                            "scan_cancel_failed");
                        untouched(); Qt.exit(0); return;
                    }
                    verify(status === 0, "scan_worker_failed");
                    advance();
                } catch (error) { fail(error); }
            });
            if (mode === "cancel") task.cancel(); else task.start();
            return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptTooSmall
            || state === PreForm.QmlImportSTLOBJState.PromptTooBig) {
            verify(!sizeSeen && (mode === "small" || mode === "large"), "unexpected_scan_size_prompt");
            sizeSeen = true;
            if (mode === "small") backend.qml_ScaleTooSmallModels(false);
            else backend.qml_ScaleTooBigModels(false);
            advance(); return;
        }
        verify(state === PreForm.QmlImportSTLOBJState.Finished, "scan_not_finished");
        verify(sizeSeen === (mode === "small" || mode === "large"), "scan_size_policy");
        const incoming = backend.qml_getImportedScene();
        verify(incoming && incoming.modelCount === (mode === "invalid" ? 0 : 1),
            "scan_failed_processors_not_filtered");
        if (mode === "invalid" || mode === "mixed")
            verify(backend.qml_GetErrors().length > 0, "scan_lost_diagnostics");
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        succeeded();
    }
    SM.StateMachine {
        id: machine
        initialState: importer
        PreForm.ImportSTLOBJState {
            id: importer
            scanToModelMode: true
            fileUrls: check.urls()
            onReturnSucceeded: check.succeeded()
            onReturnAborted: check.fail("original_scan_aborted")
        }
    }
    function begin() {
        history.clear();
        baselineIds = ids(info.scene); baselineSupports = supports(info.scene);
        baselineVolume = fixture.rawVolume(info.scene);
        if (original) machine.start();
        else {
            backend.scanToModelMode = true; backend.fileUrls = urls();
            backend.qml_StartSTLOBJLoading(10, 5);
            advance();
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            if (!argument("--target-form")) { begin(); return; }
            const task = initial.createTask(argument("--target-form"));
            verify(task, "initial_task_missing"); handles.push(task);
            task.returning.connect(status => {
                try { verify(status === 0 && initial.applyResult(), "initial_project_failed"); begin(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    })
}
