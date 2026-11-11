import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as PrintSettings
import PreFormPluginManager 1.0 as Plugins
import Core.Rendering 1.0 as Rendering
import FormFiles 1.0 as FormFiles
import Task 1.0 as Task
import NativeAutoSaveFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property AutoSaveFixture fixture: AutoSaveFixture {}
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property Native.ProjectLoader project: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Rendering.RenderTaskScheduler scheduler: Rendering.RenderTaskScheduler {}
    readonly property var tracker: LibPreForm.AppState.projectModifiedTracker
    readonly property var manager: LibPreForm.AppState.autoSaveManager
    readonly property LibPreForm.SaveFormFileController saver: LibPreForm.SaveFormFileController {
        projectInfo: Native.ProjectInfo
        registry: PrintSettings.Registry
        printSettingsApi: PrintSettings.API
        scheduler: check.scheduler
        pluginManager: Plugins.Manager
        projectModifiedTracker: check.tracker
    }
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"auto_save_roundtrip",phase:phase,
            code:typeof error === "string" ? error : "qml_exception"}));
        Qt.exit(1);
    }
    function start(handle, callback) {
        verify(handle, "native_task_missing");
        task = handle;
        const finished = function(status) {
            handle.returning.disconnect(finished);
            try { verify(status === Task.I_Task.Succeeded, "native_task_failed"); callback(); }
            catch(error) { fail(error); }
        };
        handle.returning.connect(finished);
        handle.start();
    }
    onTriggered: {
        try {
            verify(manager.enabled, "application_autosave_enabled");
            tracker.startProjectTracking();
            if (Qt.application.arguments.indexOf("--recover") >= 0) {
                phase = 4;
                verify(manager.hasRecoverableAutoSave && manager.autoSaveCreationDateString.length > 0, "native_recovery_detected");
                start(project.createTask(manager.getAutoSaveFileUrl()), function() {
                    verify(project.applyResult() && Native.ProjectInfo.scene.modelCount === 1, "native_form_recovery");
                    manager.discardAutoSave();
                    verify(!manager.hasRecoverableAutoSave && !fixture.exists(manager), "recovered_file_discarded");
                    Qt.exit(0);
                });
                return;
            }
            manager.qml_setIntervalMinutes(0);
            manager.autoSaveRequestedChanged.connect(function() { manager.triggerIfRequested(); });
            manager.triggered.connect(function() {
                try {
                    verify(phase === 2 && tracker.isProjectDirty && !tracker.isProjectEmpty, "native_dirty_save_request");
                    phase = 3;
                    start(saver.dispatchSaveFormFile(manager.getAutoSaveFileUrl(), [], false, false), function() {
                        verify(fixture.exists(manager) && FormFiles.FormFilesUtils.isFormFile(manager.getAutoSaveFileUrl()), "native_recovery_form_written");
                        verify(tracker.isProjectDirty && !tracker.hasProjectUrl && Native.ProjectInfo.scene.modelCount === 1, "autosave_preserves_live_tracking");
                        fixture.crash();
                    });
                } catch(error) { fail(error); }
            });
            phase = 1;
            const args = Qt.application.arguments;
            start(mesh.createTask(args[args.indexOf("--source-url") + 1]), function() {
                const scene = mesh.resultScene();
                verify(scene && scene.modelCount === 1, "native_mesh_read");
                phase = 2;
                verify(commands.pushScene(scene, "Autosave geometry fixture"), "native_scene_edit");
            });
        } catch(error) { fail(error); }
    }
}
