import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    property var task
    property bool saving: false
    readonly property int observedModelCount: Native.ProjectInfo.scene.modelCount
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Geometry load fixture exceeded its deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing geometry argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function watchTask() {
        const current = task;
        const expectedSaving = saving;
        const callback = function (status) {
            if (current !== task || saving !== expectedSaving)
                return;
            current.returning.disconnect(callback);
            completed(status);
        };
        current.returning.connect(callback);
        current.start();
    }

    function completed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "Native geometry task failed: " + loader.error);
            if (saving) {
                verify(Native.ProjectInfo.scene.modelCount === 1, "Saving removed the loaded model");
                Qt.exit(0);
                return;
            }
            verify(Native.ProjectInfo.projectName === "Unapplied geometry sentinel"
                && Native.ProjectInfo.scene.modelCount === 0, "Loading applied geometry before requested");
            verify(loader.applyResult() && loader.error === "", "Cannot apply the loaded mesh: " + loader.error);
            const info = Native.ProjectInfo;
            verify(info.buildVolumeCount === 1 && info.projectName === "Native mesh λ"
                && info.activeMachineTypeId === "FORM-4-0", "Loaded mesh project metadata differs");
            verify(info.scene.modelCount === 1 && info.scene.visibleModelCount === 1,
                "The native model was not restored: " + JSON.stringify({
                    count: info.scene.modelCount, visible: info.scene.visibleModelCount,
                    ids: info.scene.modelIds, visibleIds: info.scene.visibleModelIds
                }));
            verify(observedModelCount === 1, "Loading did not update the scene's QML binding");
            verify(info.activePrintSetting.versionedMaterialCode === "FLGPBK05"
                && Math.abs(info.activePrintSetting.layerThicknessAsDouble - 0.025) < 0.000001,
                "The mesh project's print setting changed");
            const volume = info.scene.visibleModelsVolume_withoutSupports_mm3;
            // This SDK value includes the material's print-scale correction.
            // Exact raw geometry and pose are checked independently by the
            // Python driver's server readback and both native mesh hashes.
            verify(Number.isFinite(volume) && Math.abs(volume / (1000 / 6) - 1) < 0.02,
                "Loaded native mesh volume differs: " + volume);
            if (Qt.application.arguments.indexOf("--preview-url") >= 0)
                verify(factory.savePreview(0, argument("--preview-url"), 1), "Cannot render the loaded native geometry");
            saving = true;
            task = factory.saveProject(argument("--roundtrip-url"));
            verify(task, "Cannot create the mesh round-trip save task");
            watchTask();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            factory.setProjectName("Unapplied geometry sentinel");
            task = loader.createTask(argument("--source-url"));
            verify(task && task.returnStatus === Task.I_Task.Initial, "Cannot create the mesh load task: " + loader.error);
            watchTask();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
