import QtQml
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as LibPreForm
import PrintSettings 1.0 as PrintSettings
import PreFormPluginManager 1.0 as Plugins
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.ProjectModifiedTracker tracker: Native.ProjectModifiedTracker {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property bool modelsOnly: Qt.application.arguments.indexOf("--models-only") >= 0
    readonly property bool preserve: Qt.application.arguments.indexOf("--preserve") >= 0
    readonly property bool cancel: Qt.application.arguments.indexOf("--cancel") >= 0
    readonly property bool cancelSupports: Qt.application.arguments.indexOf("--cancel-supports") >= 0
    property string source
    property string targetId
    property var task
    property var handles: []
    property int pending: 0
    property int successes: 0
    property int supportChoices: 0
    property int phase: 0
    property bool failed: false

    readonly property LibPreForm.LoadFormFileController controller: LibPreForm.LoadFormFileController {
        projectInfo: check.info
        commandHistory: check.history
        registry: PrintSettings.Registry
        printSettingsApi: PrintSettings.API
        pluginManager: Plugins.Manager
        projectModifiedTracker: check.tracker
        modelsOnly: check.modelsOnly
        onError: function(content) { check.fail("controller_error", {reason: /^[A-Za-z][A-Za-z0-9_]*$/.test(content.message) ? content.message : "native_error"}); }
        onWarn: function(content) { check.fail("unexpected_warning"); }
        onConflictDetected: function(content) { check.fail("unexpected_conflict", {remaining: content.remainingConflicts}); }
        onIncompatibleSupportsDetected: check.chooseSupports()
        onSucceeded: check.completed()
    }

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error, details) {
        if (failed) return;
        failed = true;
        console.error(JSON.stringify({event: "test_failure", case: "load_controller",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            details: details || {models: info.scene.modelCount, supported: info.scene.haveSupportsModelIds.length}}));
        Qt.exit(1);
    }
    function chooseSupports() {
        try {
            phase = 2;
            supportChoices++;
            verify(modelsOnly && supportChoices === 1, "unexpected_support_choice");
            verify(info.scene.modelCount === 0 && !history.canUndo, "support_choice_changed_project");
            if (cancelSupports) {
                controller.cancelSupportResolution();
                verify(info.scene.modelCount === 0 && !history.canUndo && successes === 0, "cancel_supports_changed_project");
                Qt.exit(0);
                return;
            }
            if (!preserve) {
                Qt.callLater(controller.supportCompatibilityResolved);
                return;
            }
            handles = controller.dispatchPreserveSupports();
            pending = handles.length;
            verify(pending > 0, "preserve_tasks_missing");
            for (const handle of handles) handle.returning.connect(function(status) {
                if (status !== Task.I_Task.Succeeded) { fail("preserve_task_failed"); return; }
                if (--pending === 0) Qt.callLater(controller.supportCompatibilityResolved);
            });
            for (const handle of handles) handle.start();
        } catch (error) { fail(error); }
    }
    function completed() {
        try {
            phase = 3;
            successes++;
            verify(successes === 1 && !cancel && !cancelSupports, "unexpected_success");
            verify(info.scene.modelCount === 1, "imported_model_count");
            verify(info.scene.haveSupportsModelIds.length === (modelsOnly && !preserve ? 0 : 1), "imported_support_count");
            if (modelsOnly) {
                verify(supportChoices === 1 && String(info.activePrintSetting.id) === targetId, "target_setting_changed");
                verify(!tracker.hasProjectUrl && tracker.isProjectDirty, "model_import_tracking");
                history.undo();
                verify(info.scene.modelCount === 0 && !tracker.isProjectDirty, "undo_model_import");
                history.redo();
                verify(info.scene.modelCount === 1 && tracker.isProjectDirty, "redo_model_import");
            } else {
                verify(supportChoices === 0 && info.activePrintSetting.versionedMaterialCode === "FLGPBK05", "loaded_setting_changed");
                verify(!history.canUndo && !tracker.isProjectDirty && String(tracker.projectUrl) === source, "full_import_tracking");
            }
            controller.supportCompatibilityResolved();
            controller.ackWarning();
            verify(successes === 1, "duplicate_completion");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            phase = 1;
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            source = Qt.application.arguments[index + 1];
            if (modelsOnly) {
                const target = resolver.resolve({machine_type_id: "FORM-4-0",
                    versioned_material_code: "FLGPCL05", layer_thickness_mm: 0.05});
                verify(target && factory.changePrintSetting(0, target), "target_setting");
                targetId = String(info.activePrintSetting.id);
            }
            history.clear();
            tracker.startProjectTracking();
            task = controller.dispatchLoadFormFile(source);
            verify(task && task.returnStatus === Task.I_Task.Initial, "load_task_missing");
            verify(controller.dispatchLoadFormFile(source) === null, "concurrent_load_accepted");
            if (cancel) {
                task.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Canceled && info.scene.modelCount === 0
                            && !history.canUndo && successes === 0 && !tracker.hasProjectUrl, "load_cancel_failed");
                        Qt.exit(0);
                    } catch (error) { fail(error); }
                });
                task.cancel();
            } else task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
