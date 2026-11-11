import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import Core.Rendering 1.0 as Rendering
import FormFiles 1.0 as FormFiles
import Task 1.0 as Task
import NativeAutoSaveFixture 1.0
import UI 1.1 as UI
import UI.Base as UI_Base

Timer {
    id: check
    interval: 20
    repeat: true
    running: true
    readonly property AutoSaveFixture fixture: AutoSaveFixture {}
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property var tracker: LibPreForm.AppState.projectModifiedTracker
    readonly property var manager: LibPreForm.AppState.autoSaveManager
    readonly property Rendering.RenderTaskScheduler g_renderTaskScheduler: Rendering.RenderTaskScheduler {}
    readonly property UI_Base.Action saveAction: UI_Base.Action {
        actionName: "save_as"
        property var buildVolumeIndices: null
        Component.onCompleted: UI.Actions.saveAsFile = saveAction
    }
    readonly property UI_Base.StateMachine machine: UI_Base.StateMachine {
        running: true
        stateName: "autoSaveTest"
        initialState: autoState
        LibPreForm.AutoSaveState {
            id: autoState
            canBecomeBusy: true
            stateName: "autoSave"
        }
    }
    readonly property var applicationWindow: null
    property int successfulSaves: 0
    property int attempts: 0
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"auto_save_original",phase:phase,
            code:typeof error === "string" ? error : "qml_exception"}));
        Qt.exit(1);
    }
    function start(handle, callback) {
        verify(handle, "native_task_missing");
        task = handle;
        const finished = function(status) {
            handle.returning.disconnect(finished);
            try { verify(status === Task.I_Task.Succeeded, "native_task_failed"); callback(); }
            catch(error) { fail(error); }
        };
        handle.returning.connect(finished);
        handle.start();
    }
    onTriggered: {
        try {
            if (++attempts > 200) throw "original_state_timeout";
            if (phase === 2 && successfulSaves > 0) {
                verify(successfulSaves === 1 && fixture.timer(manager).active, "original_state_restarts_timer");
                verify(fixture.exists(manager) && FormFiles.FormFilesUtils.isFormFile(manager.getAutoSaveFileUrl()), "original_state_form_written");
                verify(tracker.isProjectDirty && !tracker.hasProjectUrl, "original_state_tracking_preserved");
                fixture.crash();
            }
            if (phase !== 0 || !autoState.isIdle) return;
            verify(manager.enabled, "application_autosave_enabled");
            const saveState = autoState.idleSubStates[0].childStates.find(state => state.stateName === "newSaving");
            verify(saveState, "original_save_state_missing");
            saveState.returnSucceeded.connect(function() {
                successfulSaves++;
                manager.qml_setIntervalMinutes(2);
            });
            tracker.startProjectTracking();
            manager.qml_setIntervalMinutes(0);
            phase = 1;
            const args = Qt.application.arguments;
            start(mesh.createTask(args[args.indexOf("--source-url") + 1]), function() {
                const scene = mesh.resultScene();
                verify(scene && scene.modelCount === 1, "native_mesh_read");
                phase = 2;
                verify(commands.pushScene(scene, "Autosave geometry fixture"), "native_scene_edit");
            });
        } catch(error) { fail(error); }
    }
}
