import QtQuick
import QtQml.StateMachine as StateMachine
import Core.UI 1.0 as CoreUI
import Core.Rendering 1.0 as Rendering
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import UI.Base as UIBase

Timer {
    id: check
    interval: 20
    repeat: true
    running: true
    readonly property Rendering.RenderTaskScheduler g_renderTaskScheduler: Rendering.RenderTaskScheduler {}
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property var commands: Lib.AppState.commands
    readonly property var info: Lib.AppState.projectInfo
    readonly property var history: Lib.AppState.commandHistory
    readonly property var applicationWindow: null
    readonly property UIBase.StateMachine machine: UIBase.StateMachine {
        running: true
        stateName: "commandTest"
        initialState: idle
        UIBase.State {
            id: idle
            stateName: "idle"
            StateMachine.SignalTransition {
                signal: check.commands.duplicateSelectedModelsRequested
                targetState: duplicate
            }
        }
        CoreUI.DuplicateModelsState {
            id: duplicate
            stateName: "duplicate"
            progressArea: null
            onFinished: check.completed++
            StateMachine.SignalTransition {
                signal: duplicate.finished
                targetState: idle
            }
        }
    }
    property var task
    property int phase: 0
    property int completed: 0
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure", case:"project_commands_original", phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            completed, models:info.scene.modelCount}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            if (phase === 0 && idle.active) {
                verify(commands === Native.ProjectCommands, "app_state_command_identity");
                phase = 1;
                const args = Qt.application.arguments;
                task = mesh.createTask(args[args.indexOf("--source-url") + 1]);
                task.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Succeeded, "mesh_load");
                        commands.pushToActiveBuildVolume(mesh.resultScene(), "Original duplicate fixture");
                        commands.oneOff_selectAllModels();
                        history.clear();
                        phase = 2;
                        commands.requestDuplicateSelectedModels(2);
                    } catch(error) { fail(error); }
                });
                task.start();
            } else if (phase === 2 && completed === 1 && idle.active) {
                verify(info.scene.modelCount === 3 && history.canUndo, "original_duplicate_committed");
                history.undo();
                verify(info.scene.modelCount === 1, "original_duplicate_undo");
                history.redo();
                verify(info.scene.modelCount === 3, "original_duplicate_redo");
                Qt.exit(0);
            }
        } catch(error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 120000
        running: true
        onTriggered: check.fail("deadline")
    }
}
