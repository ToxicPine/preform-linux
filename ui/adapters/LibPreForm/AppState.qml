pragma Singleton
import QtQml
import LibPreForm.Native 1.0 as Native

QtObject {
    function qml_completeDeferredInit() { Native.ApplicationLifecycle.completeDeferredInit(); }
    readonly property QtObject sceneManager: Native.SceneManager
    readonly property QtObject projectInfo: Native.ProjectInfo
    readonly property QtObject commandHistory: Native.CommandHistory
    readonly property QtObject embeddedHttpServer: Native.EmbeddedHttpServer
    readonly property QtObject commands: Native.ProjectCommands
    readonly property QtObject projectModifiedTracker: Native.ProjectModifiedTracker {}
    readonly property QtObject autoSaveManager: Native.AutoSaveManagerFactory.create(projectModifiedTracker)
    readonly property QtObject partCageController: Native.PartCageController
    readonly property QtObject cameraManager: Native.CameraManager
    readonly property QtObject manualSupportModeManager: Native.ManualSupportModeManager {
        supportSettings: Native.SupportSettingsTracker.supportSettings
    }
    readonly property QtObject cacheUpdateController: Native.CacheUpdateControllerFactory.create(manualSupportModeManager)
    readonly property QtObject supportSettingsTracker: Native.SupportSettingsTracker
    readonly property QtObject supportSettingsController: Native.SupportSettingsController
    readonly property QtObject supportProfilesController: Native.SupportProfilesController
    readonly property QtObject autoLayoutOptionsTracker: Native.AutoLayoutOptionsTracker
    readonly property QtObject pageStateManager: Native.PageStateManager
}
