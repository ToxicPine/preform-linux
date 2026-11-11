import QtQuick
import QtQuick.Window
import Core.Rendering 1.0 as Rendering
import LibPreForm 1.0 as LibPreForm
import PreFormPluginManager 1.0 as Plugins
import ModelEditUtils 1.0 as ModelEditUtils

Window {
    id: window
    width: 800
    height: 600
    visible: true
    property bool animationStarted: false

    Rendering.RenderTaskScheduler { id: scheduler }
    Rendering.RenderingInterface {
        id: renderer
        renderTaskScheduler: scheduler
        scene: LibPreForm.AppState.projectInfo.scene
        cameraPose: LibPreForm.AppState.cameraManager.cameraPose
        minZoom: LibPreForm.AppState.cameraManager.minZoom
        drawMode: Rendering.DrawMode.DM_NORMAL
        renderingSurfaceType: Rendering.RenderingSurfaceType.Resin
        colorSchemeMode: Rendering.ColorSchemeMode.Light
        showBuildVolumeOverlay: true
        renderMetricsEnabled: true
        texturingParams: ModelEditUtils.TexturingParameters
        manualSupportModeManager: LibPreForm.AppState.manualSupportModeManager
        renderingKnobs: LibPreForm.AppState.projectInfo.activeKnobs.rendering
        buildVolumeViewSettings: Plugins.Manager.qml_getBuildVolumeViewSettings(
            Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(LibPreForm.AppState.projectInfo.activeMachineTypeId)[0])
        onRequestChangeCameraPose: (pose, animate) => {
            const camera = LibPreForm.AppState.cameraManager;
            if (animate)
                camera.animate(pose);
            else
                camera.setCameraPose(pose);
        }
    }
    Rendering.RenderingDrawArea {
        anchors.fill: parent
        renderingInterface: renderer
        continuousDraw: true
    }
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            const camera = LibPreForm.AppState.cameraManager;
            if (!window.animationStarted && camera.cameraPose.viewSize.width > 0
                    && renderer.qml_getRenderMetrics().fullFrames > 0) {
                window.animationStarted = true;
                camera.qml_CameraTop();
                afterAnimation.start();
            }
        }
    }
    Timer {
        id: afterAnimation
        interval: 1500
        onTriggered: {
            const pose = LibPreForm.AppState.cameraManager.cameraPose;
            const rotation = pose.rotation_camera_from_world;
            const norm = rotation.scalar * rotation.scalar + rotation.x * rotation.x
                + rotation.y * rotation.y + rotation.z * rotation.z;
            if (!(Number.isFinite(pose.zoom) && pose.zoom > 0
                    && Number.isFinite(pose.viewDepthScale) && pose.viewDepthScale > 0
                    && Math.abs(norm - 1) < 0.001
                    && renderer.qml_getRenderMetrics().fullFrames > 1)) {
                console.error("Native rendering or animated camera pose is invalid");
                Qt.exit(1);
                return;
            }
            Qt.exit(0);
        }
    }
    Timer {
        interval: 20000
        running: true
        onTriggered: {
            console.error("Native renderer did not produce a usable viewport");
            Qt.exit(1);
        }
    }
}
