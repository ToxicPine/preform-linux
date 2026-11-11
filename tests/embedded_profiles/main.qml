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
    property var retained
    property bool producing: false
    property string originalId
    property int phase: 0
    property var incoming
    property var librarySnapshot
    property var importedCopy
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Embedded-profile checks exceeded their deadline");
            Qt.exit(1);
        }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing embedded-profile argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function watchTask() {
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
    }

    function store(profile) {
        task = PrintSettings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(profile, storeMessage);
        verify(task && task.returnStatus === Task.I_Task.Initial, "Cannot prepare native custom-setting storage");
        watchTask();
    }

    function completed(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "Native embedded-profile task failed: "
                + loader.error + " " + storeMessage.data);
            if (phase === 1) {
                librarySnapshot = PrintSettings.Registry.qml_findPrintSetting(incoming.id);
                verify(librarySnapshot && librarySnapshot.name === incoming.name
                    && librarySnapshot.description === "Native conflict fixture", "Native storage did not publish the custom setting");
                incoming.description = "Incoming file metadata differs";
                const relation = resolver.compareImportVersion(incoming, librarySnapshot);
                const expected = incoming.version > librarySnapshot.version ? 0
                    : incoming.version < librarySnapshot.version ? 1 : 2;
                verify(relation === expected && resolver.compareImportVersion(librarySnapshot, incoming)
                    === (expected === 2 ? 2 : 1 - expected), "Native conflict versions were reversed");
                verify(resolver.shouldCopyForImport(incoming, librarySnapshot) === (relation !== 2),
                    "Native import conflict detection disagrees with the stored version");
                const content = PrintSettings.Registry.qml_makeImportConflictContent(incoming, argument("--source-url"));
                const adapted = resolver.importConflictContent(incoming, argument("--source-url"), 3);
                verify(adapted && resolver.error === "" && adapted.remainingConflicts === 3,
                    "native_conflict_content_counter");
                for (const key of ["title", "message", "firstKeepLabel", "secondKeepLabel", "firstKeepOverwritesLibrary", "firstKeepResolution", "secondKeepResolution", "dismissResolution"])
                    verify(adapted[key] === content[key], "native_conflict_content_field_" + key);
                const finalConflict = resolver.importConflictContent(incoming, argument("--source-url"), 0);
                verify(finalConflict.remainingConflicts === 0 && adapted.remainingConflicts === 3,
                    "native_conflict_content_snapshot");
                verify(!resolver.importConflictContent(null, argument("--source-url"), 0) && resolver.error.length > 0,
                    "native_conflict_content_null_input");
                verify(!resolver.importConflictContent(incoming, argument("--source-url"), -1) && resolver.error.length > 0,
                    "native_conflict_content_negative_counter");
                const firstTakesFile = resolver.resolutionTakesFileVersion(content.firstKeepResolution, relation);
                const secondTakesFile = resolver.resolutionTakesFileVersion(content.secondKeepResolution, relation);
                verify(content.title.length > 0 && content.message.length > 0
                    && content.firstKeepLabel.length > 0 && content.secondKeepLabel.length > 0
                    && firstTakesFile !== secondTakesFile
                    && content.firstKeepOverwritesLibrary === firstTakesFile
                    && !resolver.resolutionTakesFileVersion(content.dismissResolution, relation),
                    "Native conflict choices lost their labels, overwrite policy, or safe dismissal");
                verify(resolver.compareImportVersion(null, incoming) === -1 && resolver.error.length > 0,
                    "Invalid conflict input was accepted");
                verify(resolver.copyProfileForImport(null) === null && resolver.error.length > 0,
                    "An invalid imported-copy source was accepted");
                importedCopy = resolver.copyProfileForImport(incoming);
                verify(importedCopy && resolver.error === "" && String(importedCopy.id) !== String(incoming.id)
                    && importedCopy.name === incoming.name && importedCopy.version === incoming.version
                    && importedCopy.description === incoming.description
                    && importedCopy.versionedMaterialCode === incoming.versionedMaterialCode
                    && importedCopy.source === PrintSettings.PrintSetting.QmlPrintSettingSource.Custom,
                    "Native copy-for-import lost its settings or failed to assign a new identity");
                importedCopy.description = "Independent imported copy";
                verify(incoming.description === "Incoming file metadata differs"
                    && librarySnapshot.description === "Native conflict fixture", "Copy-for-import changed its source or library entry");
                phase = 2;
                store(importedCopy);
                return;
            }
            if (phase === 2) {
                const original = PrintSettings.Registry.qml_findPrintSetting(incoming.id);
                const copy = PrintSettings.Registry.qml_findPrintSetting(importedCopy.id);
                verify(original && copy && original.description === "Native conflict fixture"
                    && original.version === librarySnapshot.version
                    && copy.description === "Independent imported copy" && copy.versionedMaterialCode === "FLGPBK05"
                    && String(original.id) !== String(copy.id), "Storing the imported copy replaced the original library setting");
                verify(retained.description === "Independent snapshot edit"
                    && Native.ProjectInfo.activeMachineTypeId === "CLRK-1-2",
                    "Library conflict operations invalidated a snapshot or changed the active project");
                Qt.exit(0);
                return;
            }
            if (producing) {
                const profile = Native.ProjectInfo.activePrintSetting;
                const manifest = {event: "embedded-profile-fixture", id: String(profile.id),
                    name: profile.name, version: profile.version};
                Native.CommandHistory.undo();
                verify(Native.ProjectInfo.buildVolumeCount === 1, "Embedded fixture duplicate undo failed");
                Native.CommandHistory.undo();
                verify(String(Native.ProjectInfo.activePrintSetting.id) === originalId,
                    "Print-setting undo did not restore the original native setting");
                Native.CommandHistory.redo();
                Native.CommandHistory.redo();
                verify(String(Native.ProjectInfo.activePrintSetting.id) === manifest.id
                    && Native.ProjectInfo.activeMachineTypeId === "FORM-4-0"
                    && Native.ProjectInfo.buildVolumeCount === 2,
                    "Print-setting redo did not restore the custom setting");
                console.info(JSON.stringify(manifest));
                Qt.exit(0);
                return;
            }
            const first = loader.embeddedProfiles();
            const second = loader.embeddedProfiles();
            verify(first.length === 2 && second.length === 2 && first[0] !== second[0]
                && String(first[0].id) === String(first[1].id) && first[0] !== first[1],
                "Embedded profile snapshots are missing or share their QObject wrapper: "
                + JSON.stringify({firstCount: first.length, secondCount: second.length, error: loader.error,
                    metadata: loader.resultMetadata()}));
            retained = first[0];
            const profile = second[0];
            verify(String(profile.id) === argument("--profile-id") && profile.name === argument("--profile-name")
                && profile.version === Number(argument("--profile-version"))
                && profile.source === PrintSettings.PrintSetting.QmlPrintSettingSource.Custom
                && profile.versionedMaterialCode === "FLGPBK05"
                && Math.abs(profile.layerThicknessAsDouble - 0.025) < 0.000001,
                "The original embedded native profile changed");
            verify(profile.baseMaterial.material_Scene.identifier_machineTypeId === "FORM-4-0"
                && Math.abs(profile.baseMaterial.material_Scene.identifier_layerThickness_mm - 0.025) < 0.000001,
                "The embedded wrapper retained the active scene's default material cache");
            retained.description = "Independent snapshot edit";
            verify(profile.description === "Native conflict fixture", "Embedded profile snapshots share mutable metadata");
            verify(loader.embeddedProfiles()[0].description === "Native conflict fixture", "Editing a snapshot changed the original FORM result");
            verify(!resolver.shouldCopyForImport(null, profile) && resolver.error.length > 0,
                "Invalid native conflict-comparison input was accepted");
            verify(!resolver.shouldCopyForImport(retained, profile) && resolver.error === "",
                "Metadata-only changes created a native import conflict");
            const content = PrintSettings.Registry.qml_makeImportConflictContent(profile, argument("--source-url"));
            verify(content.title === "" && content.remainingConflicts === 0,
                "A profile absent from the library produced a conflict");
            verify(loader.createImportTask("https://invalid.example/project.form") === null,
                "A nonlocal source was accepted");
            verify(retained.description === "Independent snapshot edit" && retained.name === argument("--profile-name")
                && profile.versionedMaterialCode === "FLGPBK05", "Destroying the reader invalidated retained snapshots");
            incoming = profile;
            phase = 1;
            store(incoming);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    onTriggered: {
        try {
            producing = Qt.application.arguments.indexOf("--produce") >= 0;
            if (producing) {
                originalId = String(Native.ProjectInfo.activePrintSetting.id);
                const seed = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                    versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.025}, "DEFAULT");
                verify(seed, "Cannot resolve the Form 4 seed setting: " + resolver.error);
                retained = seed.qml_copyAndMakeCustom();
                retained.name = "Embedded custom λ";
                retained.description = "Native conflict fixture";
                verify(factory.changePrintSetting(0, retained)
                    && String(Native.ProjectInfo.activePrintSetting.id) === String(retained.id)
                    && Native.ProjectInfo.activeMachineTypeId === "FORM-4-0",
                    "Cannot apply the native custom setting through history");
                verify(factory.duplicateBuildVolume(0) === 1, "Cannot duplicate the embedded-profile fixture");
                task = factory.saveProject(argument("--source-url"));
            } else {
                task = loader.createImportTask(argument("--source-url"));
            }
            verify(task, "Cannot create the embedded-profile reader: " + loader.error);
            watchTask();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
