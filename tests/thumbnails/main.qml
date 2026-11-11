import QtQml
import LibPreForm.Native 1.0 as Native
import FormFiles 1.0 as FormFiles
import Task 1.0 as Task

Timer {
    running: true
    interval: 1
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    property var task: null

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing test argument: " + name);
        return args[index + 1];
    }

    onTriggered: {
        try {
            for (let index = 0; index < 2; ++index) {
                if (!factory.savePreview(0, argument("--preview-url"), 0))
                    throw new Error("Native build-volume preview did not render");
                if (factory.savePreview(0, argument("--empty-preview-url"), 2))
                    throw new Error("An empty visible-model scene unexpectedly has a preview");
            }
            if (factory.duplicateBuildVolume(0) !== 1)
                throw new Error("Native build-volume duplication failed");
            task = factory.saveProject(argument("--project-url"), [1], true);
            task.returning.connect((status) => {
                if (status !== Task.I_Task.Succeeded
                        || !FormFiles.FormFilesUtils.isFormFile(argument("--project-url"))) {
                    console.error("Saving with native thumbnails failed");
                    Qt.exit(1);
                } else {
                    Qt.exit(0);
                }
            });
            task.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
