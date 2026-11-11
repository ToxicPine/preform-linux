import QtQml
import Task 1.0 as Task
import SharedDeviceUtils.Tasks 1.0 as Shared

Timer {
    id: check
    running: true
    interval: 1
    property var future
    property var task
    property var result
    property var request
    property bool cancelRequested: false
    property int returns: 0
    property int reports: 0
    property int phase: 0
    property int observedStatus: -1
    function argument(name) {
        return Qt.application.arguments[Qt.application.arguments.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "firmware_download",
            code: typeof error === "string" ? error : "qml_exception", returns: returns,
            reports: reports, cancelRequested: cancelRequested, phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber,
            observedStatus: observedStatus, futureFinished: future ? future.isFinished : false,
            taskStatus: task ? task.returnStatus : -1, taskDone: task ? task.isDone() : false,
            resultUrl: result ? String(result.url) : "", resultHasError: result ? result.errorString.length > 0 : false}));
        Qt.exit(1);
    }
    function report() {
        request = new XMLHttpRequest();
        request.open("POST", argument("--report"));
        request.setRequestHeader("Content-Type", "application/json");
        request.onreadystatechange = function() {
            if (request.readyState !== XMLHttpRequest.DONE) return;
            try {
                verify(request.status === 200 && JSON.parse(request.responseText).valid,
                    "downloaded_bytes");
                reports++;
                if (argument("--case") === "lifetime" && reports === 1) {
                    task = null;
                    result = null;
                    gc();
                    Qt.callLater(function() {
                        try {
                            gc();
                            result = future.data;
                            report();
                        } catch (error) { fail(error); }
                    });
                } else Qt.exit(0);
            } catch (error) { fail(error); }
        };
        request.send(JSON.stringify({url: String(result.url)}));
    }
    function completed(status) {
        try {
            returns++;
            observedStatus = status;
            verify(returns === 1, "duplicate_completion");
            const name = argument("--case");
            const expected = name === "cancel" ? Task.I_Task.Canceled
                : name === "missing" ? Task.I_Task.Failed : Task.I_Task.Succeeded;
            verify(status === expected, "return_status");
            verify(task.isDone(), "task_not_done");
            if (name === "cancel") {
                verify(cancelRequested, "cancel_not_exercised");
                Qt.exit(0);
                return;
            }
            verify(future.isFinished, "future_unfinished");
            result = future.data;
            verify(result, "future_result_missing");
            if (name === "missing") {
                verify(result.errorString.length > 0, "network_error_missing");
                Qt.exit(0);
                return;
            }
            verify(result.errorString === "", "native_result_has_error");
            // The SDK's download task returns an absolute-path QUrl. Keep that
            // native value intact for its firmware upload task.
            verify(String(result.url).startsWith("file:") || String(result.url).startsWith("/"),
                "native_result_not_local_path");
            verify(!Shared.SharedTaskFactory.qml_makeFirmwareDownloadTask(argument("--source"), future)
                && Shared.SharedTaskFactory.error.length > 0, "finished_future_reused");
            report();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            phase = 1;
            verify(Task.FuturePrimitiveFactory !== undefined, "native_future_factory_missing");
            verify(typeof Task.FuturePrimitiveFactory.qml_makeFutureUrlResult === "function",
                "native_future_factory_method_missing");
            const textFuture = Task.FuturePrimitiveFactory.makeFutureQString();
            const mapFuture = Task.FuturePrimitiveFactory.makeFutureQVariantMap();
            verify(textFuture && mapFuture && !textFuture.isFinished && !mapFuture.isFinished,
                "native_primitive_futures");
            textFuture.data = "native future";
            mapFuture.data = {value: 7};
            verify(textFuture.isFinished && textFuture.data === "native future"
                && mapFuture.isFinished && mapFuture.data.value === 7, "native_primitive_values");
            verify(!Shared.SharedTaskFactory.qml_makeFirmwareDownloadTask(argument("--source"), textFuture),
                "foreign_future_accepted");
            future = Task.FuturePrimitiveFactory.qml_makeFutureUrlResult();
            phase = 2;
            verify(future && !future.isFinished, "native_future");
            verify(!Shared.SharedTaskFactory.qml_makeFirmwareDownloadTask(argument("--source"), null),
                "missing_future_accepted");
            phase = 3;
            task = Shared.SharedTaskFactory.qml_makeFirmwareDownloadTask(argument("--source"), future);
            verify(task && task.returnStatus === Task.I_Task.Initial
                && Shared.SharedTaskFactory.error === "", "native_task");
            phase = 4;
            task.returning.connect(function(status) {
                Qt.callLater(function() { completed(status); });
            });
            if (argument("--case") === "cancel") task.progressChanged.connect(function() {
                if (!cancelRequested && task.progress > 0) {
                    cancelRequested = true;
                    task.cancel();
                }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 60000
        onTriggered: check.fail("timeout")
    }
}
