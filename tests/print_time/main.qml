import QtQml
import LibPreForm 1.0 as LibPreForm

Timer {
    id: check
    running: true
    interval: 1

    readonly property LibPreForm.PrintTimeTracker tracker: LibPreForm.PrintTimeTracker {
        knobs: LibPreForm.AppState.projectInfo.activeKnobs
        onBackgroundTaskFinished: {
            try {
                check.verify(!backgroundTaskRunning, "running_after_completion");
                check.verify(!haveCalculation, "estimate_marked_calculated");
                check.verify(text === "", "empty_scene_estimate");
                onPrintTimeBreakdownCalculated({prePrintTime: 20});
                check.verify(haveCalculation, "breakdown_marked_estimated");
                onPrintTimeCalculated(125.9);
                check.verify(haveCalculation && text === "2\u00a0h 5\u00a0m", "calculated_time");
                onPrintTimeBreakdownCalculated({prePrintTime: 20, printingTime: 65, coolingToRemovalTime: 90});
                check.verify(prePrintText === "20\u00a0m" && printingText === "1\u00a0h 5\u00a0m"
                    && coolingToRemovalText === "1\u00a0h 30\u00a0m", "breakdown_text");
                alwaysUpdateTimeEstimateWhileEditing = false;
                check.verify(haveCalculation, "disabled_estimate_lost_calculation");
                onPrintTimeCalculated(NaN);
                check.verify(text === "2\u00a0h 5\u00a0m", "invalid_calculation_changed_result");
                Qt.exit(0);
            } catch (error) {
                check.fail(error);
            }
        }
    }

    function verify(condition, code) {
        if (!condition) throw code;
    }

    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "print_time",
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }

    onTriggered: tracker.activeBuildVolumeSwitchedTo(LibPreForm.AppState.projectInfo.scene)

    readonly property Timer deadline: Timer {
        running: true
        interval: 20000
        onTriggered: {
            check.fail("deadline");
        }
    }
}
