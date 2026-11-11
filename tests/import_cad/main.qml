import QtQuick
import QtQml.StateMachine as SM
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import UI 1.1 as UI
import NativeCadFixture 1.0

Item {
    id: check
    readonly property CadFixture fixture: CadFixture {}
    readonly property Native.ModelLoader loader: Native.ModelLoader {}
    readonly property PreForm.QmlImportSTLOBJState backend: PreForm.QmlImportSTLOBJState {
        headlessMode: true
    }
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string mode: argument("--mode")
    readonly property string geometry: argument("--geometry")
    readonly property var profiles: [[10, 5], [500, 30], [5, 2], [5, 30], [500, 2]]
    readonly property double analytic: geometry === "cylinder" ? Math.PI * 100 * 20 : 4 * Math.PI * 1000 / 3
    property int profile: 0
    property var results: []
    property var handles: []
    property var scenes: []
    property int rawPhase: 0

    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_cad",
            code: typeof error === "string" ? error : "qml_exception", geometry, mode, profile,
            results, interaction: backend.currentInteraction,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function unchanged() {
        verify(info.scene.modelCount === 0 && !history.canUndo && !history.canRedo,
            "uncommitted_import_changed_project");
    }
    function runTask(task, completed) {
        verify(task, "native_task_unavailable");
        handles.push(task);
        task.returning.connect(status => {
            try {
                verify(status === 0, "native_task_failed");
                completed();
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function record(scene, committed) {
        const count = mode === "batch" || mode.startsWith("split") ? 2 : 1;
        verify(scene && scene.modelCount === count, "imported_model_count");
        scenes.push(scene);
        const bodies = geometry === "pair" ? 2 : count;
        const volume = fixture.volume(scene) / bodies;
        verify(Number.isFinite(volume) && volume > analytic * 0.8 && volume < analytic * 1.01,
            "native_geometry_volume");
        for (const id of scene.modelIds) {
            verify(Math.abs(fixture.modelVolume(scene, id) - volume * bodies / count) < 0.001,
                "model_tessellation_differs");
        }
        results.push(volume);
        if (committed) {
            verify(history.canUndo && info.scene.modelCount === count, "missing_import_commit");
            const ids = JSON.stringify(info.scene.modelIds.map(String).sort());
            history.undo();
            verify(info.scene.modelCount === 0 && !history.canUndo && history.canRedo, "undo_cad_import");
            history.redo();
            verify(JSON.stringify(info.scene.modelIds.map(String).sort()) === ids, "redo_cad_import");
            history.undo();
            history.clear();
        } else unchanged();
    }
    function validateGeometry() {
        verify(results.length === profiles.length, "missing_tessellation_results");
        verify(Math.abs(results[2] - analytic) / analytic < 0.002, "fine_geometry_inaccurate");
        verify(results[2] - results[1] > 50, "coarse_and_fine_meshes_identical");
        // The sphere has no circular edges. Chordal refinement changes its
        // surface; the cylinder's circular edges also expose angular refinement.
        if (geometry !== "cylinder") verify(results[3] - results[1] > 50, "chordal_tolerance_ignored");
        else verify(results[4] - results[1] > 50, "angular_tolerance_ignored");
        Qt.exit(0);
    }
    function next() {
        try {
            if (profile === profiles.length) { validateGeometry(); return; }
            unchanged();
            const settings = profiles[profile];
            if (geometry === "pair") {
                rawPhase = 0;
                const split = mode.startsWith("split");
                const task = mode.endsWith("raw")
                    ? loader.createReadTask(argument("--source-url"), settings[0], settings[1], split)
                    : loader.createTask(argument("--source-url"), settings[0], settings[1], split);
                runTask(task, mode.endsWith("raw") ? rawReturned : () => {
                    record(loader.resultScene(), false);
                    profile++; Qt.callLater(next);
                });
            } else if (mode === "full") {
                runTask(loader.createTask(argument("--source-url"), settings[0], settings[1]), () => {
                    record(loader.resultScene(), false);
                    profile++; Qt.callLater(next);
                });
            } else if (mode === "raw") {
                rawPhase = 0;
                runTask(loader.createReadTask(argument("--source-url"), settings[0], settings[1]), rawReturned);
            } else if (mode === "original") {
                UI.UiPreferencesRegistry.setChordalToleranceUm(settings[0]);
                UI.UiPreferencesRegistry.setAngleToleranceDeg(settings[1]);
                machine.start();
            } else {
                backend.fileUrls = mode === "batch"
                    ? [argument("--source-url"), argument("--second-url")]
                    : [argument("--source-url")];
                backend.qml_StartSTLOBJLoading(settings[0], settings[1]);
                // A repeated start must not replace the in-flight settings.
                backend.qml_StartSTLOBJLoading(123, 23);
                advance();
            }
        } catch (error) { fail(error); }
    }
    function rawReturned() {
        if (rawPhase === 0) {
            rawPhase = 1;
            runTask(loader.createReadPhase(Native.ModelLoader.PostProcess), rawReturned);
        } else {
            verify(loader.prepareReadResult(), "cad_result_preparation_failed");
            record(loader.resultScene(), false);
            profile++; Qt.callLater(next);
        }
    }
    function advance() {
        unchanged();
        if (backend.qml_IsInProcessingState()) {
            runTask(backend.qml_ProcessSTLOBJLoading(info.scene), advance);
            return;
        }
        verify(backend.currentInteraction === PreForm.QmlImportSTLOBJState.Finished,
            "cad_controller_not_finished");
        backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
        record(info.scene, true);
        backend.qml_Reset();
        profile++; Qt.callLater(next);
    }
    function invalid() {
        for (const settings of [[0,5],[-1,5],[NaN,5],[Infinity,5],[10,0],[10,-1],[10,NaN],[10,Infinity]]) {
            verify(!loader.createTask(argument("--source-url"), settings[0], settings[1])
                && loader.error.length > 0, "invalid_native_tolerance_accepted");
            for (const headless of [false, true]) {
                backend.headlessMode = headless;
                backend.fileUrls = [argument("--source-url")];
                backend.qml_StartSTLOBJLoading(settings[0], settings[1]);
                verify(backend.currentInteraction === (headless
                    ? PreForm.QmlImportSTLOBJState.Aborted : PreForm.QmlImportSTLOBJState.ShowErrors)
                    && backend.qml_GetErrors().length > 0, "invalid_desktop_tolerance_accepted");
                backend.qml_Reset();
                unchanged();
            }
        }
        Qt.exit(0);
    }
    SM.StateMachine {
        id: machine
        initialState: importer
        PreForm.ImportSTLOBJState {
            id: importer
            headlessMode: true
            fileUrls: [check.argument("--source-url")]
            onReturnSucceeded: {
                try { check.record(check.info.scene, true); }
                catch (error) { check.fail(error); }
            }
            onReturnAborted: check.fail("original_cad_import_aborted")
            SM.SignalTransition { signal: importer.returnSucceeded; targetState: finished }
        }
        SM.FinalState { id: finished }
        onFinished: { check.profile++; Qt.callLater(check.next); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            verify(fixture.initialize(argument("--vendor-library")), "native_library_unavailable");
            history.clear();
            if (mode === "invalid") invalid(); else next();
        } catch (error) { fail(error); }
    })
    Timer { running: true; interval: 240000; onTriggered: check.fail("timeout") }
}
