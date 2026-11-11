import QtQml
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as PrintSettings
import PreFormPluginManager 1.0 as Plugins
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectLoader reader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.ProjectModifiedTracker tracker: Native.ProjectModifiedTracker {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string mode: argument("--choice")
    property string source
    property var task
    property var resolutionTask
    property var incoming
    property var libraryProfile
    property string incomingDescription
    property int conflicts: 0
    property int phase: 0
    property int successes: 0
    property bool failed: false
    readonly property Native.LoadFormFileController controller: Native.LoadFormFileController {
        projectInfo: check.info
        commandHistory: check.history
        registry: PrintSettings.Registry
        printSettingsApi: PrintSettings.API
        pluginManager: Plugins.Manager
        projectModifiedTracker: check.tracker
        onError: function(content) { check.fail("controller_error", /^[A-Za-z][A-Za-z0-9_]*$/.test(content.message) ? content.message : "native_error"); }
        onWarn: check.fail("unexpected_warning")
        onConflictDetected: function(content) { check.choose(content); }
        onSucceeded: check.completed()
    }
    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error, reason) {
        if (failed) return;
        failed = true;
        console.error(JSON.stringify({event: "test_failure", case: "load_controller_profiles",
            code: typeof error === "string" ? error : "qml_exception", phase: phase, choice: mode,
            conflicts: conflicts, reason: reason}));
        Qt.exit(1);
    }
    function begin() {
        history.clear();
        tracker.startProjectTracking();
        task = controller.dispatchLoadFormFile(source);
        verify(task, "controller_task_missing");
        task.start();
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "read_source_failed");
            const snapshots = reader.embeddedProfiles();
            verify(snapshots.length === 2 && String(snapshots[0].id) === String(snapshots[1].id), "source_profiles");
            incoming = snapshots[0];
            incomingDescription = incoming.description;
            phase = 1;
            if (mode === "missing") { begin(); return; }
            if (Qt.application.arguments.indexOf("--library-ready") >= 0) {
                libraryProfile = PrintSettings.Registry.qml_findPrintSetting(incoming.id);
                verify(libraryProfile && resolver.shouldCopyForImport(incoming, libraryProfile), "seeded_conflict_missing");
                begin();
                return;
            }
            libraryProfile = resolver.cloneProfile(incoming);
            verify(libraryProfile, "clone_library_profile");
            libraryProfile.description = "Library choice sentinel";
            task = PrintSettings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(libraryProfile, storeMessage);
            verify(task, "store_library_task");
            task.returning.connect(function(status) {
                try {
                    verify(status === Task.I_Task.Succeeded, "store_library_failed");
                    if (mode === "seed") { Qt.exit(0); return; }
                    libraryProfile = PrintSettings.Registry.qml_findPrintSetting(incoming.id);
                    verify(libraryProfile && resolver.shouldCopyForImport(incoming, libraryProfile), "fixture_conflict_missing");
                    begin();
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    function choose(content) {
        try {
            phase = 2;
            conflicts++;
            verify(mode !== "missing" && conflicts === 1 && content.remainingConflicts === 0, "conflict_deduplication");
            verify(info.scene.modelCount === 0 && !history.canUndo, "conflict_changed_live_project");
            verify(controller.resolveConflictByKeeping(2147483647, false) === null, "invalid_resolution_accepted");
            if (mode === "copy") resolutionTask = controller.resolveConflictBySavingACopy(true);
            else {
                const relation = resolver.compareImportVersion(incoming, libraryProfile);
                const fileResolution = resolver.resolutionTakesFileVersion(content.firstKeepResolution, relation)
                    ? content.firstKeepResolution : content.secondKeepResolution;
                resolutionTask = controller.resolveConflictByKeeping(mode === "file" ? fileResolution : content.dismissResolution, true);
            }
            verify(resolutionTask && resolutionTask.returnStatus === Task.I_Task.Initial, "resolution_task_missing");
            if (mode === "cancel") {
                resolutionTask.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Canceled && successes === 0
                            && !history.canUndo && !tracker.hasProjectUrl, "resolution_cancel_failed");
                        verify(PrintSettings.Registry.qml_findPrintSetting(incoming.id).description === "Library choice sentinel", "canceled_resolution_changed_library");
                        Qt.exit(0);
                    } catch (error) { fail(error); }
                });
                resolutionTask.cancel();
            } else resolutionTask.start();
        } catch (error) { fail(error); }
    }
    function completed() {
        try {
            phase = 3;
            successes++;
            verify(successes === 1 && mode !== "cancel", "unexpected_completion");
            verify(info.buildVolumeCount === 2 && !history.canUndo && !tracker.isProjectDirty, "full_project_commit");
            const selected = info.activePrintSetting;
            const library = PrintSettings.Registry.qml_findPrintSetting(incoming.id);
            if (mode === "library") {
                verify(selected.description === "Library choice sentinel" && library.description === selected.description, "library_choice_lost");
            } else if (mode === "copy") {
                verify(String(selected.id) !== String(incoming.id) && selected.description === incomingDescription, "copy_choice_lost");
                verify(library.description === "Library choice sentinel", "copy_replaced_original");
                verify(PrintSettings.Registry.qml_findPrintSetting(selected.id).description === incomingDescription, "copy_not_stored");
            } else {
                verify(String(selected.id) === String(incoming.id) && selected.description === incomingDescription, "file_choice_lost");
                verify(library && library.description === incomingDescription, "file_setting_not_stored");
            }
            const chosenId = String(selected.id);
            factory.switchToBuildVolume(info.activeBuildVolumeIndex === 0 ? 1 : 0);
            verify(String(info.activePrintSetting.id) === chosenId, "second_volume_choice_lost");
            verify(conflicts === (mode === "missing" ? 0 : 1), "unexpected_conflict_count");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            source = argument("--source-url");
            verify(source.length > 0, "source_argument_missing");
            task = reader.createImportTask(source);
            verify(task, "source_task_missing");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
