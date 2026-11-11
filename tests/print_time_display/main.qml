import QtQml
import PreFormLinux 1.0 as Native

QtObject {
    id: check
    property var input
    property int textChanges: 0
    readonly property Native.PrintTimeTracker tracker: Native.PrintTimeTracker {
        alwaysUpdateTimeEstimateWhileEditing: false
        onPrintTimeChanged: check.textChanges += 1
    }
    function verify(condition, code) {
        if (!condition) throw code;
    }

    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "print_time_display",
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    readonly property Timer start: Timer {
        running: true
        interval: 1
        onTriggered: {
            try {
                check.input = Qt.createQmlObject("import QtQml; QtObject {}", check);
                check.tracker.knobs = check.input;
                check.tracker.activeBuildVolumeSwitchedTo(check.input);
                check.tracker.onPrintTimeCalculated(125.9);
                check.verify(check.tracker.haveCalculation && check.tracker.text === "2\u00a0h 5\u00a0m", "calculated_time");
                check.tracker.onPrintTimeBreakdownCalculated({prePrintTime: 20, printingTime: 65, coolingToRemovalTime: 90});
                check.verify(check.tracker.prePrintText === "20\u00a0m"
                    && check.tracker.printingText === "1\u00a0h 5\u00a0m"
                    && check.tracker.coolingToRemovalText === "1\u00a0h 30\u00a0m", "breakdown_properties");
                check.tracker.onPrintTimeCalculated(NaN);
                check.verify(check.tracker.text === "2\u00a0h 5\u00a0m" && check.textChanges === 1, "invalid_calculation_changed_result");
                check.input.destroy();
                check.afterDestroy.start();
            } catch (error) {
                check.fail(error);
            }
        }
    }
    readonly property Timer afterDestroy: Timer {
        interval: 1
        onTriggered: {
            try {
                check.verify(check.tracker.knobs === null, "destroyed_input_retained");
                check.verify(!check.tracker.haveCalculation && check.tracker.text === "", "destroyed_input_calculation");
                check.verify(check.textChanges === 2, "text_notifications");
                Qt.exit(0);
            } catch (error) {
                check.fail(error);
            }
        }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 10000
        onTriggered: check.fail("deadline")
    }
}
