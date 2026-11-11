import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var task
    property int phase: 0
    property string originalProfile
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Raw FORM error checks exceeded their deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing raw-reader error argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function unchanged() {
        const info = Native.ProjectInfo;
        verify(info.buildVolumeCount === 1 && info.scene.modelCount === 0
            && String(info.activePrintSetting.id) === originalProfile && !Native.CommandHistory.canUndo,
            "A failed, canceled, or incomplete raw read changed the project or history");
    }

    function start() {
        try {
            task = loader.createImportTask(argument(phase === 0 ? "--missing-url" : "--invalid-url"));
            verify(task && task.returnStatus === Task.I_Task.Initial, "Cannot create the unstarted raw reader: " + loader.error);
            verify(!loader.importResult(), "An unfinished reader imported a project");
            unchanged();
            const current = task;
            const expectedPhase = phase;
            const callback = function (status) {
                if (task !== current || phase !== expectedPhase)
                    return;
                current.returning.disconnect(callback);
                completed(status);
            };
            current.returning.connect(callback);
            if (phase === 2)
                current.cancel();
            else
                current.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    function completed(status) {
        try {
            unchanged();
            if (phase === 2) {
                verify(status === Task.I_Task.Canceled && loader.error.length > 0,
                    "The raw reader lost cancellation");
            } else if (status === Task.I_Task.Failed) {
                verify(loader.error.length > 0, "A failed raw reader lost its native error");
            } else {
                const metadata = loader.resultMetadata();
                // The raw reader can succeed with no project and no flags on
                // an I/O failure. The import boundary must still reject it and
                // retain a useful diagnostic; do not invent native flags.
                verify(status === Task.I_Task.Succeeded && !metadata.hasProject
                    && metadata.fatalErrors.length >= 0 && metadata.warnings.length >= 0,
                    "An invalid raw FORM result became a usable project: " + JSON.stringify(metadata));
            }
            verify(!loader.importResult() && loader.error.length > 0,
                "An invalid raw result was imported or lost its rejection diagnostic");
            phase += 1;
            if (phase < 3) {
                Qt.callLater(start);
            } else {
                verify(loader.createImportTask("https://invalid.example/project.form") === null,
                    "A nonlocal raw FORM source was accepted");
                verify(!loader.importResult(), "A rejected source retained an importable old result");
                unchanged();
                Qt.exit(0);
            }
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        originalProfile = String(Native.ProjectInfo.activePrintSetting.id);
        start();
    }
}
