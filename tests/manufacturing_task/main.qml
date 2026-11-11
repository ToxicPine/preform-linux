import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import ManufacturingTaskFixture 1.0

Timer {
    id: check
    running: true
    interval: 1
    readonly property TaskProbe probe: TaskProbe {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var loadTask
    property var task
    property var future
    property string scenario: ""
    property int position: -1
    property bool canceled: false
    property int returnedStatus: -1
    property real maximumProgress: 0
    readonly property var cases: Qt.application.arguments.includes("--scenario") ? [argument("--scenario")] : ["success", "caller_deleted", "part_error", "form_error",
        "checkout_error", "invalid_checkout", "cancel_before", "cancel_progress", "cancel_result", "cancel_save", "cancel_part", "cancel_form", "cancel_checkout", "unstarted"]

    function verify(ok, code) { if (!ok) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function fail(error) {
        probe.reportFailure(JSON.stringify({event:"test_failure",case:"manufacturing_task",
            code:typeof error === "string" ? error : "qml_exception",scenario,
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            status:task ? task.returnStatus : -1,returnedStatus,progress:task ? task.progress : -1,
            futureFinished:future ? future.isFinished : false,
            resultCode:future && future.isFinished && /^[A-Za-z]+$/.test(future.data.errorString) ? future.data.errorString : ""}));
        Qt.exit(1);
    }
    function next() {
        try {
            if (task) { probe.release(task); task = null; }
            if (future) { probe.release(future); future = null; }
            ++position;
            if (position === cases.length) { Qt.exit(0); return; }
            scenario = cases[position];
            canceled = scenario === "cancel_result";
            returnedStatus = -1;
            maximumProgress = 0;
            future = probe.future();
            task = probe.upload(future,scenario);
            verify(task && task.returnStatus === Task.I_Task.Initial, "native_initial_task");
            if (scenario === "unstarted") { Qt.callLater(next); return; }
            if (scenario === "shutdown_unstarted") { Qt.exit(0); return; }
            if (scenario === "caller_deleted") { probe.release(future); future = null; }
            task.returning.connect(returned);
            task.progressChanged.connect(() => {
                maximumProgress = Math.max(maximumProgress, task.progress);
                if (scenario === "cancel_progress" && !canceled && task.progress > 0) {
                    canceled = true;
                    task.cancel();
                }
            });
            if (scenario === "cancel_before") { canceled = true; task.cancel(); }
            task.start();
        } catch(error) { fail(error); }
    }
    function returned(status) {
        returnedStatus = status;
        try {
            if (scenario.startsWith("shutdown_") && canceled) {
                verify(!future.isFinished && probe.notifications() === 0, "shutdown_future_untouched");
                verify(status === Task.I_Task.Failed || status === Task.I_Task.Canceled, "shutdown_task_aborted");
                return;
            }
            if (scenario.startsWith("cancel_")) {
                verify(canceled && status === Task.I_Task.Canceled, "native_canceled_task");
                verify(future.isFinished === (scenario === "cancel_result")
                    && probe.notifications() === (scenario === "cancel_result" ? 1 : 0), "canceled_future_state");
            } else if (scenario === "success" || scenario === "caller_deleted") {
                verify(status === Task.I_Task.Succeeded, "native_successful_task");
                if (future) {
                    verify(future.isFinished && probe.notifications() === 1, "caller_future_notified_once");
                    verify(future.data.url.toString() === "https://checkout.invalid/native" && future.data.errorString === "", "native_checkout_result");
                }
                verify(maximumProgress >= 0.9, "native_task_progress");
            } else {
                verify(status === Task.I_Task.Failed, "native_failed_task");
                verify(future.isFinished && probe.notifications() === 1 && future.data.errorString.length > 0, "native_failure_result");
            }
            Qt.callLater(next);
        } catch(error) { fail(error); }
    }
    readonly property Timer cancellation: Timer {
        interval: 5
        repeat: true
        running: true
        onTriggered: {
            if (!task || canceled || (!scenario.startsWith("cancel_") && !scenario.startsWith("shutdown_"))) return;
            const stage = scenario.split("_")[1];
            const threshold = stage === "save" ? 0.05 : stage === "part" ? 0.3 : stage === "form" ? 0.6 : stage === "checkout" ? 0.9 : 2;
            if (task.progress >= threshold) {
                canceled = true;
                if (scenario.startsWith("shutdown_")) {
                    verify(!future.isFinished, "pending_shutdown_future");
                    Qt.exit(0);
                } else task.cancel();
            }
        }
    }
    readonly property Timer deadline: Timer { interval: 180000; running: true; onTriggered: fail("native_task_timeout") }
    onTriggered: {
        try {
            loadTask = loader.createTask(argument("--project"));
            verify(loadTask, "native_project_task");
            loadTask.returning.connect(status => {
                try {
                    verify(status === Task.I_Task.Succeeded && loader.applyResult(), "native_project_loaded");
                    next();
                } catch(error) { fail(error); }
            });
            loadTask.start();
        } catch(error) { fail(error); }
    }
}
