import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as PreForm
import Core.Rendering 1.0 as Rendering
import PreFormPluginManager 1.0 as Plugins
import ModelEditUtils 1.0 as ModelEditUtils
import Task 1.0 as Task
import NativeSaveFixture 1.0

Window {
    id: window
    width: 800
    height: 600
    visible: true
    signal ready
    property bool loaded: false
    property var loadTask
    readonly property SaveFixture fixture: SaveFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property var g_renderTaskScheduler: scheduler
    property var renderingScheduler: scheduler
    readonly property var g_cameraManager: PreForm.AppState.cameraManager
    readonly property var applicationWindow: window
    readonly property string mode: argument("--mode")
    readonly property url root: argument("--test-root")
    readonly property url destination: argument("--destination")
    property alias drawing: area.visible
    readonly property var renderMetrics: renderer.qml_getRenderMetrics()
    function frames() { return renderer.qml_getRenderMetrics().fullFrames; }
    Rendering.RenderTaskScheduler { id: scheduler }
    Rendering.RenderingInterface {
        id: renderer
        renderTaskScheduler: renderingScheduler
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
    Rendering.RenderingDrawArea { id: area; anchors.fill: parent; renderingInterface: renderer }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        fixture.fail(typeof error === "string" ? error : "qml_exception",
            error.lineNumber || 0, error.fileName || "", error.name || "");
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            loadTask = loader.createTask(argument("--project"));
            loadTask.returning.connect(status => {
                try {
                    verify(status === Task.I_Task.Succeeded && loader.applyResult(), "save_source_load_failed");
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
            if (!loaded || g_cameraManager.cameraPose.viewSize.width <= 0 || window.frames() <= 0) return;
            stop();
            window.ready();
        }
    }
    Timer { interval: 120000; running: true; onTriggered: fail("save_controller_deadline") }
}
