import QtQml
import LibPreForm.Native 1.0 as Native
import FormFiles 1.0 as FormFiles
import Task 1.0 as Task

Timer {
    id: test
    interval: 1
    running: true
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    property var task: null
    property int phase: 0

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing test argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function startTask(url) {
        const selections = {3: [1], 4: [1, 0], 5: [-1, 999]};
        task = phase === 0 ? factory.saveProject(url, [], false)
            : phase < 3 ? factory.saveProject(url) : factory.saveProject(url, selections[phase]);
        verify(task !== null, "Native save task is missing");
        verify(task.returnStatus === Task.I_Task.Initial, "Save task started before its caller requested it");
        task.returning.connect(completed);
        if (phase === 2)
            task.cancel();
        else
            task.start();
    }

    function completed(status) {
        try {
            task.returning.disconnect(completed);
            verify(task.isDone(), "Save completion was emitted before the task finished");
            if (phase === 0) {
                verify(status === Task.I_Task.Succeeded, "Native project saving failed");
                verify(FormFiles.FormFilesUtils.isFormFile(argument("--save-url")),
                    "Saved project is not recognized as a FORM file");
                phase = 1;
                // Start on the next event-loop turn, after the current task's signal returns.
                test.restart();
            } else if (phase === 1) {
                verify(status === Task.I_Task.Failed, "An unwritable destination did not produce a failed task");
                phase = 2;
                test.restart();
            } else {
                if (phase === 2)
                    verify(status === Task.I_Task.Canceled, "A canceled save task did not report cancellation");
                else
                    verify(status === Task.I_Task.Succeeded, "Build-volume selection saving failed");
                verify(Native.ProjectInfo.buildVolumeCount === 2, "Saving changed the live project's build volumes");
                if (phase === 5) {
                    Qt.exit(0);
                } else {
                    phase += 1;
                    test.restart();
                }
            }
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            if (Qt.application.arguments.indexOf("--inspect-url") >= 0) {
                verify(FormFiles.FormFilesUtils.isFormFile(argument("--inspect-url")),
                    "FORM content recognition incorrectly depends on the file extension");
                Qt.exit(0);
            } else {
                if (phase === 0) {
                    verify(Native.ProjectInfo.buildVolumeCount === 1, "The test project has an unexpected initial state");
                    factory.renameBuildVolume(0, "Primary λ");
                    verify(factory.duplicateBuildVolume(0) === 1, "Native duplication returned the wrong build-volume index");
                    factory.renameBuildVolume(1, "Secondary β");
                    verify(Native.ProjectInfo.buildVolumeCount === 2, "Native build-volume duplication failed");
                }
                startTask(argument(["--save-url", "--failure-url", "--cancel-url", "--subset-url", "--reverse-url", "--invalid-url"][phase]));
            }
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    readonly property Timer deadline: Timer {
        running: true
        interval: 45000
        onTriggered: {
            console.error("Native project save task timed out");
            Qt.exit(1);
        }
    }
}
