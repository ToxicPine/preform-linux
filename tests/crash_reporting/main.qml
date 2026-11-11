import QtQml
import LibPreForm 1.0 as LibPreForm

Timer {
    interval: 1
    running: true
    readonly property LibPreForm.QmlCrashReporter reporter: LibPreForm.QmlCrashReporter {}
    onTriggered: {
        try {
            const args = Qt.application.arguments;
            const phase = args[args.indexOf("--test-phase") + 1];
            if (phase === "enabled") {
                if (!reporter.enable() || !reporter.enable())
                    throw new Error("Native crash reporting did not enable idempotently");
            } else if (phase === "invalid") {
                if (reporter.enable())
                    throw new Error("Crash reporting accepted an invalid database path");
            } else if (phase === "unconfigured") {
                if (reporter.enable())
                    throw new Error("Crash reporting used the upstream endpoint without configuration");
            } else if (!["startup", "refused", "unanswered"].includes(phase)) {
                throw new Error("Unknown crash-reporter phase");
            }
            reporter.disable();
            reporter.disable();
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
