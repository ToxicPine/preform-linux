import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var task
    property int phase: 0
    property string initialProfile
    property string initialMachine
    property string sentinel
    property bool producing: false
    property int expectedVolumes: 1
    property var expectedProfiles
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: {
            console.error("FORM load fixture exceeded its deadline");
            Qt.exit(1);
        }
    }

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

    function unchanged() {
        verify(Native.ProjectInfo.projectName === sentinel
            && Native.ProjectInfo.buildVolumeCount === expectedVolumes
            && Native.ProjectInfo.activeMachineTypeId === initialMachine
            && String(Native.ProjectInfo.activePrintSetting.id) === initialProfile,
            "An incomplete, failed, or canceled FORM task changed the live project");
    }

    function start() {
        try {
            const source = argument(phase === 0 ? "--missing-url" : phase === 1 ? "--invalid-url" : "--source-url");
            task = loader.createTask(source);
            verify(task && loader.error === "", "Cannot create native FORM task: " + loader.error);
            verify(task.returnStatus === Task.I_Task.Initial, "FORM task started before requested");
            verify(!loader.applyResult() && loader.error.length > 0, "Unstarted FORM task applied a project");
            verify(loader.createTask(source) === null && loader.error.length > 0, "A pending task was silently replaced");
            unchanged();
            watchTask();
            if (phase === 2)
                task.cancel();
            else
                task.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    function watchTask() {
        const current = task;
        const expectedPhase = phase;
        const callback = function (status) {
            if (task !== current || phase !== expectedPhase)
                return;
            current.returning.disconnect(callback);
            completed(status);
        };
        current.returning.connect(callback);
    }

    function completed(status) {
        try {
            verify(task.isDone(), "FORM task returned before completion");
            if (producing) {
                verify(status === Task.I_Task.Succeeded, "Native fixture save failed");
                verify(Native.ProjectInfo.activeBuildVolumeIndex === 1,
                    "Saving changed the live project's active build volume");
                if (phase < 2) {
                    phase += 1;
                    Qt.callLater(function () {
                        task = factory.saveProject(argument(phase === 1 ? "--subset-url" : "--reverse-url"),
                            phase === 1 ? [0] : [1, 0]);
                        watchTask();
                        task.start();
                    });
                    return;
                }
                const profiles = [];
                for (let i = 0; i < Native.ProjectInfo.buildVolumeCount; ++i) {
                    factory.switchToBuildVolume(i);
                    const profile = Native.ProjectInfo.activePrintSetting;
                    profiles.push({id: String(profile.id), material: profile.versionedMaterialCode,
                        code: profile.printSettingCode, thickness: profile.layerThicknessAsDouble,
                        machine: Native.ProjectInfo.activeMachineTypeId});
                }
                console.info(JSON.stringify({event: "form-fixture", profiles: profiles}));
                Qt.exit(0);
                return;
            }
            unchanged();
            if (phase <= 1) {
                verify(status === Task.I_Task.Failed && loader.error.length > 0,
                    "Invalid FORM file did not report the native failure");
                verify(!loader.applyResult(), "A failed load task applied a project");
            } else if (phase === 2) {
                verify(status === Task.I_Task.Canceled && !loader.applyResult() && loader.error.length > 0,
                    "Canceled FORM task did not retain cancellation");
            } else if (phase === 3) {
                verify(status === Task.I_Task.Succeeded, "Valid native FORM loading failed: " + loader.error);
                const beforeStatus = task.returnStatus;
                const applied = loader.applyResult();
                verify(applied && loader.error === "", "Cannot apply the loaded project: " + JSON.stringify({
                    applied: applied, beforeStatus: beforeStatus, afterStatus: task.returnStatus,
                    error: loader.error, name: Native.ProjectInfo.projectName, volumes: Native.ProjectInfo.buildVolumeCount
                }));
                verify(Native.ProjectInfo.projectName === "Roundtrip λ" && Native.ProjectInfo.buildVolumeCount === 2,
                    "Loaded native project lost its name or build volumes");
                expectedVolumes = 2;
                factory.switchToBuildVolume(0);
                verify(Native.ProjectInfo.activeBuildVolumeName === "Primary λ", "First loaded build volume differs");
                factory.switchToBuildVolume(1);
                verify(Native.ProjectInfo.activeBuildVolumeName === "Secondary β", "Second loaded build volume differs");
                for (let i = 0; i < expectedProfiles.length; ++i) {
                    factory.switchToBuildVolume(i);
                    const profile = Native.ProjectInfo.activePrintSetting;
                    const actual = {id: String(profile.id), material: profile.versionedMaterialCode,
                        code: profile.printSettingCode, thickness: profile.layerThicknessAsDouble,
                        machine: Native.ProjectInfo.activeMachineTypeId};
                    verify(JSON.stringify(actual) === JSON.stringify(expectedProfiles[i]),
                        "Loading changed the saved native print setting: "
                        + JSON.stringify({expected: expectedProfiles[i], actual: actual}));
                }
                verify(!loader.applyResult() && loader.error.length > 0, "A project result could be applied twice");
                factory.setProjectName("Superseded result sentinel");
                sentinel = Native.ProjectInfo.projectName;
                initialProfile = String(Native.ProjectInfo.activePrintSetting.id);
                initialMachine = Native.ProjectInfo.activeMachineTypeId;
            } else {
                verify(status === Task.I_Task.Succeeded, "Cannot prepare the superseded-result check");
                verify(loader.createTask("https://invalid.example/project.form") === null && loader.error.length > 0,
                    "A nonlocal FORM source was accepted");
                verify(!loader.applyResult(), "A rejected new request applied an older result");
                unchanged();
                Qt.exit(0);
                return;
            }
            phase += 1;
            Qt.callLater(start);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            initialProfile = String(Native.ProjectInfo.activePrintSetting.id);
            initialMachine = Native.ProjectInfo.activeMachineTypeId;
            producing = Qt.application.arguments.indexOf("--produce") >= 0;
            if (producing) {
                factory.setProjectName("Roundtrip λ");
                factory.renameBuildVolume(0, "Primary λ");
                verify(factory.duplicateBuildVolume(0) === 1, "Cannot create the second build volume");
                factory.renameBuildVolume(1, "Secondary β");
                factory.switchToBuildVolume(1);
                task = factory.saveProject(argument("--source-url"));
                watchTask();
                task.start();
            } else {
                expectedProfiles = JSON.parse(argument("--expected-profiles"));
                verify(!loader.applyResult() && loader.error.length > 0, "Missing load result was applied");
                factory.setProjectName("Live project sentinel");
                sentinel = Native.ProjectInfo.projectName;
                start();
            }
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
