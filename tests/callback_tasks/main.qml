import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    property var task
    property int phase: 0
    property int calls: 0
    property int expectedCalls: 0
    property var doomed
    readonly property Timer deadline: Timer {
        interval: 60000
        running: true
        onTriggered: check.fail("deadline")
    }
    readonly property Timer settle: Timer {
        interval: 50
        onTriggered: {
            try {
                check.verify(check.calls === check.expectedCalls, "canceled_callback_executed");
                check.phase++;
                check.start();
            } catch (error) {
                check.fail(error);
            }
        }
    }

    function succeed() { calls++; return ""; }
    function failShort() { calls++; return "no"; }
    function failLong() { calls++; return "Native callback failure λ ".repeat(128); }
    function invalidResult() { calls++; return 1; }
    function cancelSelf() { calls++; task.cancel(); return ""; }

    function fail(code) {
        console.error(JSON.stringify({event: "test_failure", case: "callback_tasks",
            code: typeof code === "string" ? code : "qml_exception", phase: phase,
            calls: calls, expectedCalls: expectedCalls}));
        Qt.exit(1);
    }
    function verify(condition, code) { if (!condition) throw code; }

    function completed(status) {
        try {
            task.returning.disconnect(completed);
            // The SDK reports an aborted operation as Failed; explicit handle
            // cancellation is Canceled. A destroyed receiver must never run.
            const canceled = phase === 4 || phase === 5 || phase === 7;
            const expectedStatus = canceled ? Task.I_Task.Canceled
                : phase === 0 ? Task.I_Task.Succeeded : Task.I_Task.Failed;
            verify(status === expectedStatus, "task_status");
            verify(calls === expectedCalls, "callback_count");
            if (phase >= 4) {
                settle.start();
            } else {
                phase++;
                Qt.callLater(start);
            }
        } catch (error) {
            fail(error);
        }
    }

    function start() {
        try {
            if (phase === 8) {
                verify(factory.callbackTask("Invalid target", null, "succeed()") === null,
                    "absent_target_accepted");
                verify(factory.callbackTask("Invalid method", check, "missing()") === null,
                    "absent_method_accepted");
                Qt.exit(0);
                return;
            }
            const signatures = ["succeed()", "failShort()", "failLong()", "invalidResult()"];
            const signature = phase < 4 ? signatures[phase] : phase === 7 ? "cancelSelf()" : "succeed()";
            let receiver = check;
            if (phase === 6) {
                doomed = Qt.createQmlObject("import QtQml; QtObject { function succeed() { return ''; } }", check);
                receiver = doomed;
            }
            task = factory.callbackTask("Native callback " + phase, receiver, signature);
            verify(task && task.returnStatus === Task.I_Task.Initial && task.name() === "Native callback " + phase,
                "task_initial_state");
            task.returning.connect(completed);
            if (phase < 4 || phase === 7)
                expectedCalls++;
            if (phase === 4) {
                task.cancel();
            } else if (phase === 6) {
                doomed.destroy();
                Qt.callLater(function () { task.start(); });
            } else {
                task.start();
                if (phase === 5)
                    task.cancel();
            }
        } catch (error) {
            fail(error);
        }
    }

    onTriggered: start()
}
