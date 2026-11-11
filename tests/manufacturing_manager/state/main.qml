import QtQuick
import QtQuick.Window
import QtQml.StateMachine as StateMachine
import LibPreForm.Native 1.0 as Native
import FormNow 1.0 as FormNow
import Task 1.0 as Task
import NativeManufacturingFixture 1.0

Window {
    id: check
    width: 1440
    height: 900
    readonly property var applicationWindow: check
    readonly property ManufacturingFixture fixture: ManufacturingFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var loadTask
    property var taskState
    property bool accepted: false
    property bool canceled: false
    readonly property string scenario: argument("--scenario")

    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        fixture.reportFailure(JSON.stringify({event:"test_failure",case:"manufacturing_order",scenario,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            accepted,canceled,taskStatus:taskState ? taskState.returnStatus : -1}));
        Qt.exit(1);
    }
    function safely(action) { try { action(); } catch(error) { fail(error); } }
    StateMachine.StateMachine {
        id: flow
        initialState: quoting
        FormNow.ManufacturingQuotingState {
            id: quoting
            StateMachine.SignalTransition { signal: quoting.finished; targetState: done }
        }
        StateMachine.FinalState { id: done }
        onFinished: check.safely(() => {
            check.verify(check.scenario === "success", "unexpected_closed_dialog");
            const opened = check.fixture.urls();
            check.verify(opened.length === 1 && opened[0].startsWith("https://checkout.invalid/native"), "original_checkout_navigation");
            Qt.exit(0);
        })
    }
    Timer {
        interval: 10
        repeat: true
        running: true
        onTriggered: check.safely(() => {
            if (!quoting.activeDialog || !quoting.active) return;
            if (!check.accepted) {
                if (!FormNow.Manager.quoteAvailable || FormNow.Manager.isQuoteUpdating) return;
                check.taskState = check.fixture.findState(quoting, "task");
                check.verify(check.taskState, "original_task_state");
                check.accepted = true;
                quoting.activeDialog.accepted();
                return;
            }
            if (check.scenario === "cancel" && !check.canceled && check.taskState.tasks.length > 0
                    && check.taskState.tasks[0].progress >= 0.6) {
                check.canceled = true;
                quoting.activeDialog.progressArea.cancelTask();
                return;
            }
            if (!check.taskState.active && !quoting.activeDialog.uploadInProgress) {
                if (check.scenario === "failure" && check.taskState.returnStatus === Task.I_Task.Failed) {
                    check.verify(quoting.activeDialog.errorText.length > 0 && check.fixture.urls().length === 0, "original_failure_message");
                    check.verify(check.taskState.futureUrlOrError.isFinished, "original_failure_future");
                    Qt.exit(0);
                } else if (check.scenario === "cancel" && check.canceled) {
                    check.verify(check.taskState.returnStatus === Task.I_Task.Canceled
                        && quoting.activeDialog.errorText === "" && check.fixture.urls().length === 0, "original_cancel_state");
                    Qt.exit(0);
                }
            }
        })
    }
    Timer { interval: 120000; running: true; onTriggered: check.fail("order_state_timeout") }
    Component.onCompleted: safely(() => {
        fixture.interceptUrls();
        FormNow.Manager.quoteRequestsEnabled = true;
        loadTask = loader.createTask(argument("--first-project"));
        verify(loadTask, "project_task");
        loadTask.returning.connect(status => safely(() => {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "project_applied");
            FormNow.Manager.qml_sceneUpdateHandler(Native.ProjectInfo.scene, Native.ProjectInfo.activeKnobs);
            flow.running = true;
        }));
        loadTask.start();
    })
}
