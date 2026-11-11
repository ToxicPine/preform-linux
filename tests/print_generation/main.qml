import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as PreForm
import Core.Rendering 1.0 as Rendering
import PreFormPluginManager 1.0 as Plugins
import ModelEditUtils 1.0 as ModelEditUtils
import UI.ListModels 1.0 as Models
import PrintSettings 1.0 as PrintSettings
import Form4.Tasks 1.0 as Form4Tasks
import Common 1.0 as Common
import Task 1.0 as Task
import Presets 1.0 as Presets
import DashboardConnectionManager 1.0 as Dashboard
import NativePrintGenerationFixture 1.0

Window {
    id: check
    width: 800
    height: 600
    visible: true
    property var loadTask
    property var result
    property var printer
    property bool loaded: false
    property bool canceled: false
    property int printTimeMinutes: 0
    property int progressEvents: 0
    readonly property string mode: argument("--mode")
    readonly property PrintGenerationFixture fixture: PrintGenerationFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Models.JobSetupPrintersListModel printers: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
    }
    Rendering.RenderTaskScheduler { id: scheduler }
    Rendering.RenderingInterface {
        id: renderer
        renderTaskScheduler: scheduler
        renderMetricsEnabled: true
        scene: Native.ProjectInfo.scene
        cameraPose: PreForm.AppState.cameraManager.cameraPose
        minZoom: PreForm.AppState.cameraManager.minZoom
        drawMode: Rendering.DrawMode.DM_NORMAL
        renderingSurfaceType: Rendering.RenderingSurfaceType.Resin
        colorSchemeMode: Rendering.ColorSchemeMode.Light
        texturingParams: ModelEditUtils.TexturingParameters
        manualSupportModeManager: PreForm.AppState.manualSupportModeManager
        renderingKnobs: Native.ProjectInfo.activeKnobs.rendering
        buildVolumeViewSettings: Plugins.Manager.qml_getBuildVolumeViewSettings(
            Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(Native.ProjectInfo.activeMachineTypeId)[0])
        onRequestChangeCameraPose: (pose, animate) => {
            const camera = PreForm.AppState.cameraManager;
            if (animate) camera.animate(pose);
            else camera.setCameraPose(pose);
        }
    }
    Rendering.RenderingDrawArea {
        anchors.fill: parent
        renderingInterface: renderer
    }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        fixture.fail(typeof error === "string" ? error : "qml_exception");
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            loadTask = loader.createTask(argument("--project"));
            loadTask.returning.connect(status => {
                try {
                    verify(status === Task.I_Task.Succeeded && loader.applyResult(), "project_load_failed");
                    loaded = true;
                } catch (error) { fail(error); }
            });
            loadTask.start();
        } catch (error) { fail(error); }
    })
    function startGeneration() {
        printer = printers.printers.find(item => item.isVirtual && item.displayName === "Form 4");
        verify(printer !== undefined, "form4_printer_missing");
        const knobs = Native.ProjectInfo.activeKnobs;
        // Match the original Form4PrintGenerationState's factory and argument order.
        result = Form4Tasks.Form4TaskFactory.qml_makePrintTasks(
            printer, "Linux fixture λ", "", Dashboard.DashboardConnectionManager.userInfo,
            false, scheduler, Native.ProjectInfo.scene,
            PrintSettings.Registry.qml_findPrintSettingFromMaterialSceneKnobs(knobs.material_Scene),
            PrintSettings.API, Common.Paths.qml_makeNewTemporaryPossiblyTempDir(), knobs,
            {AllKnobs: JSON.stringify(knobs.getKeyValuePairs(), null, 4),
                OverriddenKnobs: JSON.stringify(knobs.getLoadedOverrides(), null, 4)},
            PreForm.AppState.cameraManager.cameraPose,
            PreForm.AppState.supportSettingsTracker.supportSettings,
            Presets.Registry.segmentData(Presets.Registry.getWorkingPreset()));
        verify(result.success && result.task && result.printGenerationStateMonitor, "native_factory_failed");
        result.printGenerationStateMonitor.progressMessageChanged.connect(() => progressEvents++);
        result.printGenerationStateMonitor.printTimeCalculated.connect(minutes => printTimeMinutes = minutes);
        result.task.returning.connect(returned);
        if (mode === "cancel_progress") {
            result.task.progressChanged.connect(() => {
                if (!canceled && result.task.progress > 0) {
                    canceled = true;
                    result.task.cancel();
                }
            });
        } else if (mode === "cancel_before") {
            canceled = true;
            result.task.cancel();
        }
        result.task.start();
    }
    function returned(status) {
        try {
            verify(status === (mode === "complete" ? Task.I_Task.Succeeded : Task.I_Task.Canceled), "native_task_status");
            verify(mode === "complete" || canceled, "native_cancellation_not_requested");
            verify(mode !== "complete" || (printTimeMinutes > 0
                && result.futureThumbnailTaskResult.isFinished && progressEvents > 0), "native_generation_incomplete");
            verify(!result.futureErrorString.isFinished, "unexpected_generation_error");
            verify(fixture.save(Form4Tasks.Form4TaskFactory, printer, result, {
                mode: mode, status: status, canceled: canceled,
                print_time_minutes: printTimeMinutes,
                thumbnail_finished: result.futureThumbnailTaskResult.isFinished,
                progress_events: progressEvents,
                frames: renderer.qml_getRenderMetrics().fullFrames
            }, argument("--test-root")), "generation_result_save_failed");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    Timer {
        interval: 100
        repeat: true
        running: true
        onTriggered: {
            if (!loaded || PreForm.AppState.cameraManager.cameraPose.viewSize.width <= 0
                || renderer.qml_getRenderMetrics().fullFrames <= 0) return;
            stop();
            try { startGeneration(); } catch (error) { fail(error); }
        }
    }
    Timer {
        interval: 120000
        running: true
        onTriggered: fail("generation_deadline")
    }
}
