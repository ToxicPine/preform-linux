import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import MaterialRegistry 1.0 as Materials
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models
import UI.Base as Base
import Consumables 1.0 as Consumables
import UI 1.1 as UI

Window {
    id: check
    width: 1500
    height: 1000
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Base.Action action: Base.Action {}
    readonly property Component controllerComponent: Component { Job.JobSetupController {} }
    readonly property Job.JobSetupController controller: Job.JobSetupController {
        pluginManager: Plugins.Manager
        printSettingsRegistry: Settings.Registry
        materialRegistry: Materials.Registry
        printerListProvider: Plugins.Manager.printersListProvider
        printerListModelForPrinterTypeSelector: Models.JobSetupPrintersListModel {
            sourceModel: Plugins.Manager.printersListModel
            enableVirtualPrinters: true
            enableRemotePrinters: true
            allowedMachineTypes: Plugins.Manager.qml_getMachineTypesSupportedByWorkspace(Native.ProjectInfo.scene.workspace)
        }
        printer: Native.ProjectInfo.activePrinter
        materialSceneKnobs: Native.ProjectInfo.activeKnobs.material_Scene
        enableMinimizeSeamline: false
        enableJobLabel: false
        timelapseEnabled: true
    }
    property Job.I_DeviceInfoModel device
    property var steps
    property string activeData
    property string phase: "initial"
    property int applied: 0
    property int closed: 0
    property int sceneChanges: 0
    property int printerChanges: 0
    Connections {
        target: check.controller
        function onMaterialSceneKnobsChanged() { ++check.sceneChanges; }
        function onPrinterChanged() { ++check.printerChanges; }
    }
    Loader { id: modal; anchors.fill: parent }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_controller",
            code: typeof error === "string" ? error : "qml_exception", phase,
            factoryCode: factory.error, sceneChanges, printerChanges,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function project() { return JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()); }
    function texts(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        for (const child of item.children || []) texts(child, result);
    }
    function applyButton(item) {
        if (item.text === "Apply" && typeof item.clicked === "function" && item.enabled && item.visible) return item;
        for (const child of item.children || []) {
            const result = applyButton(child);
            if (result) return result;
        }
        return null;
    }
    function profileMatches() {
        verify(controller.isConfirmButtonEnabled && controller.printSetting
            && controller.printSetting.versionedMaterialCode === controller.materialCode
            && controller.printSetting.name === controller.printSettingName,
            "native_profile_matches_controller");
        verify(controller.printSetting.qml_supportsMachineTypeModel(controller.machineTypeForScene),
            "selected_profile_supports_scene_machine");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeData = project();
            const properties = Consumables.ConsumableProperties;
            const prefixes = ["missingPrefix", "unknownPrefix", "openModePrefix", "unusedPrefix", "mismatchPrefix"];
            verify(prefixes.every(name => typeof properties[name] === "string" && properties[name].length > 0)
                && new Set(prefixes.map(name => properties[name])).size === 5,
                "original_consumable_properties_registered");
            for (const code of ["", properties.missingPrefix, properties.unknownPrefix, "FLGPBK05"]) {
                verify(UI.MaterialUiHelpers.qml_getMaterialNameWithVersion(code)
                    === properties.materialCodeToNameWithVersion(code), "material_labels_use_native_database");
            }
            verify(UI.MaterialUiHelpers.qml_getMaterialNameWithVersion(properties.mismatchPrefix) === "Mismatch",
                "original_mismatch_label");
            steps = controller.stepList;
            verify(steps.length === 4 && steps.map(step => step.shortTitle).join("|")
                === "Printer|Material|Layer Thickness|Print Settings", "original_controller_steps");
            verify(controller.topLevelSteps.length === 4 && controller.sectionList.length === 0,
                "base_controller_keeps_flat_steps");
            verify(controller.titleText === "" && controller.confirmButtonText === "Apply"
                && !controller.showPresetTextField && controller.presetTextFieldValue === "",
                "base_controller_presentation");
            profileMatches();
            verify(controller.shouldClearSupports, "original_support_compatibility_polarity");
            const firstCopy = controller.materialSceneKnobs;
            verify(firstCopy !== controller.materialSceneKnobs
                && factory.sceneKnobsEqual(firstCopy, Native.ProjectInfo.activeKnobs.material_Scene),
                "scene_getter_returns_independent_native_copy");
            const notifications = sceneChanges;
            controller.materialSceneKnobs = firstCopy;
            verify(sceneChanges === notifications, "equal_scene_assignment_is_silent");
            controller.qml_refreshSelectionsIfNeeded();
            const updated = controller.qml_getUpdatedPrintSetting();
            verify(updated && controller.stepList.every((step, index) => step === steps[index])
                && project() === activeData, "refresh_and_apply_copy_preserve_project_and_steps");
            device = controller.deviceInfoModel;
            verify(device.visible && device.title === "Printer Details", "core_device_model_selected");
            verify(!controller.showCameraFeedDropdown && !controller.snapShotMode && !controller.isRtspVideoFeed,
                "virtual_printer_camera_gate");
            controller.requestShowFullScreenCameraView();
            verify(!controller.showFullScreenCameraFeed, "virtual_camera_fullscreen_stays_hidden");
            controller.requestHideFullScreenCameraView();
            phase = "original_modal";
            modal.setSource("qrc:/qt/qml/UI/JobSetup/JobSetupModal.qml", {
                jobSetupController: controller, manageDevicesAction: action,
                downloadLogsAction: action, uploadDiagnosticPrintAction: action,
                downloadHistoryAction: action
            });
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 250
        onTriggered: {
            try {
                verify(modal.status === Loader.Ready && modal.item, "original_modal_loads");
                const labels = [];
                texts(modal.item, labels);
                verify(labels.includes("Choose Printer") && labels.includes("Choose Material")
                    && labels.includes("Choose Layer Thickness") && labels.includes("Choose Print Settings")
                    && labels.includes("Apply"), "complete_modal_renders_all_native_steps");
                phase = "selection";
                const materials = steps[1].materialSelectionModel;
                const alternative = materials.listModels.find(card => !card.isGroupCard && !card.isCustom
                    && !card.isOpenMaterialCard && !materials.qml_isCardSelected(card));
                verify(alternative, "alternate_native_material");
                const previousCode = controller.materialCode;
                materials.qml_selectMaterial(alternative);
                verify(controller.materialCode !== previousCode, "selection_reaches_controller");
                profileMatches();
                verify(controller.shouldClearSupports === factory.supportKnobsEqual(
                    resolver.supportKnobs(Native.ProjectInfo.activePrintSetting),
                    resolver.supportKnobs(controller.printSetting)),
                    "original_getter_compares_full_native_support_providers");
                phase = "scene_reset";
                controller.materialSceneKnobs = Native.ProjectInfo.activeKnobs.material_Scene;
                // An equal source is intentionally ignored: preserve dialog edits.
                verify(controller.materialCode !== previousCode, "equal_source_preserves_dialog_edits");
                controller.printer = null;
                device = controller.deviceInfoModel;
                verify(device.visible && device.title === "Printer Details", "null_assignment_keeps_existing_printer");
                const empty = controllerComponent.createObject(check);
                verify(!empty.deviceInfoModel.visible && empty.deviceInfoModel.title === "", "unconfigured_controller_selects_empty_model");
                empty.destroy();
                controller.printer = Native.ProjectInfo.activePrinter;
                device = controller.deviceInfoModel;
                verify(device.visible && device.title === "Printer Details", "core_device_model_restored");
                verify(controller.stepList.every((step, index) => step === steps[index])
                    && project() === activeData, "edits_and_printer_switches_preserve_steps_and_project");
                const apply = applyButton(modal.item);
                verify(apply, "original_apply_control_available");
                modal.item.applyRequested.connect(() => ++check.applied);
                modal.item.closeRequested.connect(() => ++check.closed);
                apply.clicked();
                verify(applied === 1 && closed === 1 && project() === activeData,
                    "original_apply_forwards_to_workflow_without_mutating_project");
                controller.qml_saveJobSetupSelections();
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
