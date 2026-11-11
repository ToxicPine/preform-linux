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
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Build-volume selection load exceeded its deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing selection argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function completed(status) {
        try {
            task.returning.disconnect(completed);
            verify(status === Task.I_Task.Succeeded && loader.applyResult(),
                "Cannot restore the saved selection: " + loader.error);
            const expected = JSON.parse(argument("--expected-volumes"));
            const info = Native.ProjectInfo;
            verify(info.activeBuildVolumeIndex === Number(argument("--expected-active")),
                "Saved selection restored the wrong active volume: " + info.activeBuildVolumeIndex);
            verify(info.buildVolumeCount === expected.length, "Saved selection has the wrong volume count");
            for (let i = 0; i < expected.length; ++i) {
                factory.switchToBuildVolume(i);
                const profile = info.activePrintSetting;
                verify(info.activeBuildVolumeName === expected[i].name,
                    "Saved selection changed the volume order or name");
                const actual = {id: String(profile.id), material: profile.versionedMaterialCode,
                    code: profile.printSettingCode, thickness: profile.layerThicknessAsDouble,
                    machine: info.activeMachineTypeId};
                verify(JSON.stringify(actual) === JSON.stringify(expected[i].profile),
                    "Saved selection changed a volume's print setting");
            }
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            task = loader.createTask(argument("--source-url"));
            verify(task, "Cannot load the saved selection: " + loader.error);
            task.returning.connect(completed);
            task.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
