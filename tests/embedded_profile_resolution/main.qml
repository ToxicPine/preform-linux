import QtQml
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as PrintSettings
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    property var task
    property int phase: 0
    property var original
    property var libraryProfile
    property var importedCopy
    property var expected
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Embedded profile resolution exceeded its deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing profile resolution argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function start(next, nextPhase) {
        verify(next, "Cannot prepare the native resolution task: " + loader.error);
        task = next;
        phase = nextPhase;
        const current = task;
        const callback = function (status) {
            if (task !== current || phase !== nextPhase)
                return;
            current.returning.disconnect(callback);
            completed(status);
        };
        current.returning.connect(callback);
        current.start();
    }

    function profileData(profile) {
        return {id: String(profile.id), name: profile.name, description: profile.description,
            version: profile.version, material: profile.versionedMaterialCode,
            thickness: profile.layerThicknessAsDouble};
    }

    function verifyVolumes(profiles) {
        verify(Native.ProjectInfo.buildVolumeCount === profiles.length,
            "Conflict resolution changed the native build-volume count");
        for (let i = 0; i < profiles.length; ++i) {
            factory.switchToBuildVolume(i);
            const actual = profileData(Native.ProjectInfo.activePrintSetting);
            verify(JSON.stringify(actual) === JSON.stringify(profiles[i]),
                "Conflict resolution lost a selected setting in volume " + i + ": "
                + JSON.stringify({actual: actual, expected: profiles[i]}));
        }
    }

    function completed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "Native resolution task failed: "
                + loader.error + " " + storeMessage.data);
            if (phase === 0) {
                const profiles = loader.embeddedProfiles();
                verify(profiles.length === 2, "The conflict fixture lost a repeated embedded UUID");
                original = profiles[0];
                libraryProfile = PrintSettings.Registry.qml_findPrintSetting(original.id);
                verify(libraryProfile && libraryProfile.description === "Native conflict fixture",
                    "Cannot find the original stored library setting");
                libraryProfile.description = "Chosen library metadata";
                verify(!loader.replaceEmbeddedProfile(original.id, null) && loader.error.length > 0,
                    "An invalid replacement setting was accepted");
                verify(!loader.replaceEmbeddedProfile("{00000000-0000-0000-0000-000000000000}", libraryProfile),
                    "A null embedded UUID was accepted");
                verify(!loader.replaceEmbeddedProfile("{00000000-0000-4000-8000-000000000001}", libraryProfile),
                    "An absent embedded UUID was accepted");
                verify(loader.replaceEmbeddedProfile(original.id, libraryProfile) && loader.error === "",
                    "Cannot select the library profile: " + loader.error);
                const selected = loader.embeddedProfiles();
                verify(selected.length === 2 && selected.every(p => p.description === libraryProfile.description)
                    && original.description === "Native conflict fixture",
                    "Selecting a profile changed a snapshot or skipped a matching volume");
                libraryProfile.description = "Subsequent wrapper edit";
                verify(loader.embeddedProfiles().every(p => p.description === "Chosen library metadata")
                    && Native.ProjectInfo.activeMachineTypeId === "CLRK-1-2" && !Native.CommandHistory.canUndo,
                    "A replacement borrowed its wrapper or changed the live project early");
                const chosen = profileData(selected[0]);
                expected = [chosen, chosen];
                verify(loader.importResult(), "Cannot import the chosen library setting: " + loader.error);
                verifyVolumes(expected);
                verify(!loader.replaceEmbeddedProfile(original.id, original) && loader.error.length > 0,
                    "An imported FORM result remained mutable");
                Native.CommandHistory.undo();
                verify(Native.ProjectInfo.buildVolumeCount === 1 && !Native.CommandHistory.canUndo,
                    "Undo of the resolved import did not reset the pristine project");
                Native.CommandHistory.redo();
                verifyVolumes(expected);
                start(loader.createImportTask(argument("--source-url")), 1);
                return;
            }
            if (phase === 1) {
                const fresh = loader.embeddedProfiles();
                verify(fresh.length === 2 && fresh.every(p => p.description === "Native conflict fixture"),
                    "Replacing parsed settings changed the original FORM file");
                importedCopy = resolver.copyProfileForImport(fresh[0]);
                verify(importedCopy && String(importedCopy.id) !== String(original.id),
                    "Cannot prepare the native imported copy: " + resolver.error);
                importedCopy.description = "Chosen imported copy";
                start(PrintSettings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(importedCopy, storeMessage), 2);
                return;
            }
            if (phase === 2) {
                const stored = PrintSettings.Registry.qml_findPrintSetting(importedCopy.id);
                verify(stored && stored.description === importedCopy.description,
                    "The selected imported copy was not stored");
                verify(loader.replaceEmbeddedProfile(original.id, stored),
                    "Cannot select the saved imported copy: " + loader.error);
                verify(loader.embeddedProfiles().every(p => String(p.id) === String(stored.id)),
                    "The copied identity was not applied to every matching build volume");
                verify(!loader.replaceEmbeddedProfile(original.id, original),
                    "The replaced embedded UUID remained in the pending project");
                verify(loader.importResult(), "Cannot import the selected copy: " + loader.error);
                const copied = profileData(stored);
                expected = [expected[0], expected[1], copied, copied];
                verifyVolumes(expected);
                Native.CommandHistory.undo();
                verifyVolumes(expected.slice(0, 2));
                Native.CommandHistory.redo();
                verifyVolumes(expected);
                start(factory.saveProject(argument("--save-url")), 3);
                return;
            }
            if (phase === 3) {
                start(loader.createTask(argument("--save-url")), 4);
                return;
            }
            verify(loader.applyResult(), "Cannot restore the resolved project: " + loader.error);
            verifyVolumes(expected);
            verify(original.description === "Native conflict fixture",
                "Loading the saved project invalidated a retained original profile");
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            verify(!loader.replaceEmbeddedProfile("{00000000-0000-4000-8000-000000000001}", null),
                "A missing FORM result accepted a profile replacement");
            const pending = loader.createImportTask(argument("--source-url"));
            verify(!loader.replaceEmbeddedProfile("{00000000-0000-4000-8000-000000000001}", null),
                "An unstarted FORM result accepted a profile replacement");
            start(pending, 0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
