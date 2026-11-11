import QtQml
import QtCore as QtCore
import Core.Scene 1.0 as CoreScene
import FeatureFlags 1.0 as FeatureFlags
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property QtCore.Settings preferences: QtCore.Settings { category: "UiPreferencesRegistry" }
    readonly property string flagName: "preform-flag-allowModelsOutsideBuildDefault"
    property var task
    property int phase: 0
    property var expectedSnap: []
    readonly property var cases: [
        // Incoming Default overrides saved Dental only for a pristine project.
        {workspace: CoreScene.Workspace.Dental, flag: true, snap: false},
        {workspace: CoreScene.Workspace.Dental, flag: true, snap: true},
        {workspace: CoreScene.Workspace.Default, flag: true, snap: false},
        {workspace: CoreScene.Workspace.Default, flag: false, snap: true},
        {workspace: CoreScene.Workspace.Dental, flag: false, allow: true, snap: false},
        {workspace: CoreScene.Workspace.Default, flag: true, allow: false, snap: true}
    ]
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Native import preference checks exceeded their deadline");
            Qt.exit(1);
        }
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function source() {
        const args = Qt.application.arguments;
        const index = args.indexOf("--source-url");
        verify(index >= 0 && index + 1 < args.length, "Missing preference fixture source");
        return args[index + 1];
    }

    function verifyVolumes(expected) {
        verify(Native.ProjectInfo.buildVolumeCount === expected.length,
            "Preference import changed the build-volume count");
        for (let i = 0; i < expected.length; ++i) {
            factory.switchToBuildVolume(i);
            verify(Native.ProjectInfo.scene.snapInside === expected[i],
                "Import preference changed or lost volume " + i + " positioning in phase " + phase);
        }
    }

    function start() {
        try {
            const current = cases[phase];
            preferences.setValue("workspace", current.workspace);
            if (current.allow !== undefined)
                preferences.setValue("allowModelsOutsideBuild", current.allow);
            preferences.sync();
            FeatureFlags.DynamicManager.qml_setOverride(flagName, current.flag);
            verify(FeatureFlags.DynamicManager.qml_enabled(flagName) === current.flag,
                "Cannot configure the native import-positioning feature flag");
            task = loader.createImportTask(source());
            verify(task, "Cannot create the native preference import: " + loader.error);
            task.returning.connect(completed);
            task.start();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    function completed(status) {
        try {
            task.returning.disconnect(completed);
            verify(status === Task.I_Task.Succeeded, "Cannot read the preference fixture: " + loader.error);
            const metadata = loader.resultMetadata();
            verify(metadata.buildVolumeCount === 2 && metadata.firstWorkspace === CoreScene.Workspace.Default,
                "The preference fixture lost its incoming workspace");
            verify(loader.importResult(), "Cannot apply the native preference import: " + loader.error);
            const prior = expectedSnap.slice();
            expectedSnap = [...prior, cases[phase].snap, cases[phase].snap];
            verifyVolumes(expectedSnap);
            if (phase > 0) {
                Native.CommandHistory.undo();
                verifyVolumes(prior);
                Native.CommandHistory.redo();
                verifyVolumes(expectedSnap);
            }
            phase++;
            if (phase === cases.length) {
                Qt.exit(0);
                return;
            }
            Qt.callLater(start);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: start()
}
