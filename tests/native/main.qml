import QtQml
import Core.Scene 1.0 as CoreScene
import FeatureFlags 1.0 as FeatureFlags
import Neediness 1.0 as Neediness
import Printability 1.0 as Printability
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as LibPreForm
import PreFormPluginManager 1.0 as Plugins
import ModelEditUtils 1.0 as ModelEditUtils
import Common 1.0 as Common
import MaterialRegistry 1.0 as Materials
import PrintSettings 1.0 as PrintSettings
import Form4.Tasks 1.0 as Form4Tasks
import FormFiles 1.0 as FormFiles
import Task 1.0 as Task
import DashboardConnectionManager 1.0 as Dashboard

Timer {
    id: check
    interval: 1
    running: true
    readonly property LibPreForm.FileWatcher fileWatcher: LibPreForm.FileWatcher {}

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    onTriggered: {
        try {
            verify(CoreScene.Workspace.Default === 0 && CoreScene.Workspace.Dental === 1,
                "Native workspace enums are missing");
            verify(LibPreForm.PreFormQmlEnums.NT_NEUTRAL === 0 && LibPreForm.PreFormQmlEnums.NT_SUCCESS === 1
                && LibPreForm.PreFormQmlEnums.NT_WARNING === 2 && LibPreForm.PreFormQmlEnums.NT_ERROR === 3
                && LibPreForm.PreFormQmlEnums.ERR_FILE_DOESNT_EXIST === 203,
                "Recovered desktop enum tables are missing");
            verify(Common.BuildType.isPublic(), "Pinned upstream binary is not a public release");
            verify(!FormFiles.FormFilesUtils.isFormFile(Qt.resolvedUrl("main.qml")),
                "Native FORM file recognition accepted a QML source file");
            verify(Task.I_Task.Succeeded === 0 && Task.I_Task.Failed === 1 && Task.I_Task.Canceled === 2,
                "Native task completion status contract is missing");
            const project = Native.ProjectInfo;
            verify(PrintSettings.API === PrintSettings.Api, "Upstream print-settings API alias is missing");
            verify(typeof Dashboard.DashboardConnectionManager.isLoggingIn === "boolean",
                "Native Dashboard connection manager is missing");
            verify(Dashboard.DashboardConnectionManager.isLoggedIn === false && !Dashboard.DashboardConnectionManager.userInfo,
                "Dashboard account integration should remain inactive until connected");
            verify(LibPreForm.AppState.projectInfo === project, "AppState does not expose the native project");
            verify(LibPreForm.AppState.sceneManager === Native.SceneManager, "AppState does not expose the native scene manager");
            fileWatcher.update(project.scene);
            verify(!fileWatcher.qml_anyModelOutOfDate(), "The empty native scene has outdated source files");
            verify(project.buildVolumeCount === 1, "Native project has no build volume");
            verify(project.scene !== null && project.activePrinter !== null, "Native scene or printer is missing");
            verify(project.activeKnobs !== null && project.activePrintSetting !== null, "Native material defaults are missing");
            const machineTypes = Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(project.activeMachineTypeId);
            verify(machineTypes.length === 1, "Native plugin manager cannot resolve the active machine");
            verify(Plugins.Manager.qml_getBuildVolumeViewSettings(machineTypes[0]) !== undefined, "Native build-volume view settings are missing");
            verify(Materials.Registry !== null && PrintSettings.Registry !== null && PrintSettings.Api !== null,
                "Native material and print-setting registries are missing");
            const estimate = Form4Tasks.Form4TaskFactory.qml_makePrintTimeEstimation_min(project.scene, Materials.Registry);
            verify(estimate === undefined || estimate === null || (typeof estimate === "number" && estimate >= 0),
                "Native print-time estimator returned an invalid result");
            const camera = LibPreForm.AppState.cameraManager;
            verify(camera.cameraPose !== null, "Native camera pose is missing");
            verify(camera.cameraPose.zoom > 0 && camera.cameraPose.viewDepthScale > 0, "Native camera pose is uninitialized");
            verify(camera.buildVolume_user_x_mm > 0 && camera.buildVolume_user_y_mm > 0, "Camera does not frame the build volume");
            verify(Math.abs(camera.buildVolume_user_z_mm - project.scene.buildVolumeHeight_mm) < 0.001, "Camera bounds differ from the native scene");
            verify(typeof ModelEditUtils.TexturingParameters.amplitude === "number", "Native texturing parameters are missing");
            verify(LibPreForm.AppState.manualSupportModeManager.initialized === false, "Manual support editing should start inactive");
            const flags = FeatureFlags.DynamicManager;
            verify(typeof flags.embeddedServerMenuItemEnabled === "boolean", "Missing native feature flags");

            const minima = Printability.MinimaCache;
            const minimaEnabled = minima.enabledForMachineType;
            minima.enabledForMachineType = !minimaEnabled;
            verify(minima.enabledForMachineType === !minimaEnabled, "MinimaCache setter failed");
            minima.enabledForMachineType = minimaEnabled;

            const neediness = Neediness.NeedinessCache;
            const warning = neediness.hasOverlappingModelsWarning;
            let signals = 0;
            const changed = () => { signals += 1; };
            neediness.hasOverlappingModelsWarningChanged.connect(changed);
            neediness.hasOverlappingModelsWarning = !warning;
            verify(neediness.hasOverlappingModelsWarning === !warning, "NeedinessCache setter failed");
            verify(signals === 1, "Native property notification failed");
            neediness.hasOverlappingModelsWarning = warning;
            neediness.hasOverlappingModelsWarningChanged.disconnect(changed);
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
