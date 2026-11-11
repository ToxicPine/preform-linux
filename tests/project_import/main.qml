import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property var history: Native.CommandHistory
    readonly property int observedModels: Native.ProjectInfo.scene.modelCount
    property var task
    property int phase: 0
    property var firstMetadata
    property string originalName
    property var importedProfile
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Native FORM import exceeded its deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing import argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function profile() {
        const info = Native.ProjectInfo;
        const setting = info.activePrintSetting;
        return {machine: info.activeMachineTypeId, material: setting.versionedMaterialCode,
            code: setting.printSettingCode, thickness: setting.layerThicknessAsDouble};
    }

    function start() {
        try {
            task = phase === 2 ? factory.saveProject(argument("--save-url"))
                : loader.createImportTask(argument("--source-url"));
            verify(task && task.returnStatus === Task.I_Task.Initial, "Cannot create the unstarted import task: " + loader.error);
            const current = task;
            const expectedPhase = phase;
            const callback = function (status) {
                if (current !== task || phase !== expectedPhase)
                    return;
                current.returning.disconnect(callback);
                completed(status);
            };
            current.returning.connect(callback);
            current.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    function completed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "Native raw FORM task failed: " + loader.error);
            if (phase === 2) {
                Qt.exit(0);
                return;
            }
            const info = Native.ProjectInfo;
            const count = Number(argument("--expected-volumes"));
            const models = Number(argument("--expected-models"));
            const metadata = loader.resultMetadata();
            verify(metadata.hasProject && metadata.buildVolumeCount === count
                && metadata.fatalErrors.length === 0 && metadata.warnings.length === 0
                && metadata.software.softwareName.length > 0
                && metadata.software.softwareBuildVersion.indexOf("3.64.2") >= 0,
                "Original FORM metadata was not retained: " + JSON.stringify(metadata));
            if (phase === 0) {
                firstMetadata = metadata;
                verify(info.buildVolumeCount === 1 && observedModels === 0 && !history.canUndo,
                    "Reading a raw FORM file changed the live project or history");
                verify(!loader.applyResult(), "Raw FORM result bypassed command history");
            } else {
                verify(JSON.stringify(metadata) === JSON.stringify(firstMetadata), "Reading again changed retained FORM metadata");
                verify(info.buildVolumeCount === count && observedModels === models,
                    "Replacing a raw reader destroyed the imported native data");
            }
            verify(loader.importResult() && loader.error === "", "Cannot import the original FORM result: " + loader.error);
            verify(info.buildVolumeCount === count * (phase + 1) && observedModels === models
                && history.canUndo && history.undoString.length > 0,
                "The native import did not publish its volumes, model, or undo command");
            verify(!loader.importResult(), "A raw FORM result was imported twice");
            if (phase === 0) {
                importedProfile = profile();
            } else {
                history.undo();
                verify(info.buildVolumeCount === count && observedModels === models,
                    "Undo did not remove only the second import");
                history.redo();
                verify(info.buildVolumeCount === count * 2 && observedModels === models,
                    "Redo did not restore the second import");
                history.undo();
                history.undo();
                // Native ImportBuildVolumesCommand resets a formerly pristine
                // project on undo, retaining the imported job's print settings.
                verify(info.buildVolumeCount === 1 && observedModels === 0 && info.projectName === originalName
                    && JSON.stringify(profile()) === JSON.stringify(importedProfile) && !history.canUndo,
                    "Undo did not reset the empty project with its native job settings: " + JSON.stringify({
                        count: info.buildVolumeCount, models: observedModels, actualModels: info.scene.modelCount,
                        name: info.projectName, originalName: originalName, profile: profile(),
                        importedProfile: importedProfile, canUndo: history.canUndo, active: info.activeBuildVolumeIndex
                    }));
                history.redo();
                verify(info.buildVolumeCount === count && observedModels === models
                    && info.projectName === firstMetadata.projectName,
                    "Redo did not restore the first imported project");
                history.clear();
            }
            phase += 1;
            Qt.callLater(start);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        originalName = Native.ProjectInfo.projectName;
        start();
    }
}
