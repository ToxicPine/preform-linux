import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import UI.Base as Base
import Form4.UI 1.0 as Form4UI
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as PreForm
import Core.Rendering 1.0 as Rendering
import PreFormPluginManager 1.0 as Plugins
import ModelEditUtils 1.0 as ModelEditUtils
import UI.ListModels 1.0 as Models
import DataCollectionConsent 1.0 as Consent
import Task 1.0 as Task
import NativePrintFlowFixture 1.0

Window {
    id: check
    width: 800
    height: 600
    visible: true
    property var loadTask
    property bool loaded: false
    readonly property string mode: argument("--mode")
    readonly property PrintFlowFixture fixture: PrintFlowFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Models.JobSetupPrintersListModel printers: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
    }
    // These scope names are dependencies of the original print state.
    readonly property var g_cameraManager: PreForm.AppState.cameraManager
    readonly property var knobs: Native.ProjectInfo.activeKnobs
    readonly property var visiblePrintTimeTracker: PreForm.PrintTimeTracker { knobs: check.knobs }
    Rendering.RenderTaskScheduler { id: g_renderTaskScheduler }
    Rendering.RenderingInterface {
        id: renderer
        renderTaskScheduler: g_renderTaskScheduler
        renderMetricsEnabled: true
        scene: Native.ProjectInfo.scene
        cameraPose: g_cameraManager.cameraPose
        minZoom: g_cameraManager.minZoom
        drawMode: Rendering.DrawMode.DM_NORMAL
        renderingSurfaceType: Rendering.RenderingSurfaceType.Resin
        colorSchemeMode: Rendering.ColorSchemeMode.Light
        texturingParams: ModelEditUtils.TexturingParameters
        manualSupportModeManager: PreForm.AppState.manualSupportModeManager
        renderingKnobs: Native.ProjectInfo.activeKnobs.rendering
        buildVolumeViewSettings: Plugins.Manager.qml_getBuildVolumeViewSettings(
            Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(Native.ProjectInfo.activeMachineTypeId)[0])
        onRequestChangeCameraPose: (pose, animate) => {
            if (animate) g_cameraManager.animate(pose);
            else g_cameraManager.setCameraPose(pose);
        }
    }
    Rendering.RenderingDrawArea { anchors.fill: parent; renderingInterface: renderer }
    UI.ProgressArea { id: progress; anchors.bottom: parent.bottom; width: parent.width }
    Base.StateMachine {
        id: flow
        stateName: "print-test"
        initialState: printState
        Form4UI.PrintGenerationState {
            id: printState
            stateName: "form4-generation"
            jobName: "Linux print flow λ"
            jobCustomUserLabel: ""
            progressArea: progress
            scene: Native.ProjectInfo.scene
            onRequestFinished: {
                try {
                    verify(taskStatus === PreForm.PreFormQmlEnums.TS_COMPLETED, "print_flow_status");
                    verify(fixture.save({status: taskStatus, frames: renderer.qml_getRenderMetrics().fullFrames},
                        argument("--test-root")), "print_flow_save_failed");
                    Qt.exit(0);
                } catch (error) { fail(error); }
            }
            onRequestFailed: fail("original_print_state_failed")
            onRequestCanceled: fail("original_print_state_canceled")
        }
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
                    verify(status === Task.I_Task.Succeeded && loader.applyResult(), "print_flow_load_failed");
                    loaded = true;
                } catch (error) { fail(error); }
            });
            loadTask.start();
        } catch (error) { fail(error); }
    })
    Timer {
        interval: 100
        repeat: true
        running: true
        onTriggered: {
            if (!loaded || g_cameraManager.cameraPose.viewSize.width <= 0
                || renderer.qml_getRenderMetrics().fullFrames <= 0) return;
            stop();
            try {
                Consent.QmlDataCollectionConsent.setUserAnswer(false, mode !== "declined");
                printState.selectedPrinter = printers.printers.find(item => item.isVirtual && item.displayName === "Form 4");
                verify(printState.selectedPrinter !== undefined, "form4_printer_missing");
                flow.running = true;
            } catch (error) { fail(error); }
        }
    }
    Timer { interval: 120000; running: true; onTriggered: fail("print_flow_deadline") }
}
