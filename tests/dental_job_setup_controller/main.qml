import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import MaterialRegistry 1.0 as Materials
import Presets 1.0 as Presets
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models
import UI.Base as Base
import NativeDentalControllerFixture 1.0 as Fixtures

Window {
    id: check
    width: 1500
    height: 1000
    visible: true
    readonly property var applicationWindow: check
    readonly property Base.Action action: Base.Action {}
    readonly property Fixtures.DentalControllerFixture fixture: Fixtures.DentalControllerFixture {}
    readonly property Native.PresetFactory presetFactory: Native.PresetFactory {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Component controllerComponent: Component { Job.DentalJobSetupController {} }
    readonly property Job.DentalJobSetupController controller: Job.DentalJobSetupController {
        pluginManager: Plugins.Manager
        printSettingsRegistry: Settings.Registry
        materialRegistry: Materials.Registry
        presetsRegistry: Presets.Registry
        printerListProvider: Plugins.Manager.printersListProvider
        printerListModelForPrinterTypeSelector: Models.JobSetupPrintersListModel {
            sourceModel: Plugins.Manager.printersListModel
            enableVirtualPrinters: true
            enableRemotePrinters: true
            allowedMachineTypes: Plugins.Manager.machineTypes
        }
        printer: Native.ProjectInfo.activePrinter
        materialSceneKnobs: Native.ProjectInfo.activeKnobs.material_Scene
    }
    property var steps
    property var entered
    property var original
    property string phase: "initial"
    property string projectBefore
    property var workflow

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"dental_job_setup_controller",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function project() { return JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()); }
    function texts(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        for (const child of item.children || []) texts(child,result);
    }
    function stable() {
        verify(controller.stepList.length === 8 && steps.every((step,index)=>step === controller.stepList[index]),"step_identities_changed");
        let number=1;
        for (const step of steps) if (step.visible) verify(step.stepNumber === number++,"visible_step_numbering");
    }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            projectBefore=project();
            const defaults=Presets.Registry.getDefaultPresets();
            verify(defaults.length === 26,"default_catalog");
            const args=Qt.application.arguments;
            const root=args[args.indexOf("--test-root")+1];
            verify(fixture.save(controller,root+"controller.json"),"metadata_saved");
            steps=controller.stepList;
            verify(steps.length === 8 && steps[0].shortTitle === "Preset" && steps[1].shortTitle === "Template"
                && steps[2].shortTitle === "Printer" && steps[6].shortTitle === "Orientation" && steps[7].shortTitle === "Supports","stable_eight_step_order");
            verify(controller.titleText === "" && controller.confirmButtonText === "Apply" && !controller.showPresetTextField
                && steps[0].visible && !steps[1].visible && steps[2].visible && !steps[6].visible && !steps[7].visible,"initial_apply_mode");
            stable();

            phase="create";
            controller.qml_requestAddPresetFromTemplate(defaults[0]);
            verify(controller.titleText === "New Preset" && controller.confirmButtonText === "Save & Apply" && controller.showPresetTextField
                && !steps[0].visible && steps[1].visible && !steps[2].visible && steps[6].visible && steps[7].visible,"create_mode");
            verify(controller.isConfirmButtonEnabled && controller.materialCode === "FLFMGR01" && controller.printSetting,"template_profile_selected");
            stable();
            controller.presetTextFieldValue="Dental α";
            const orientations=steps[6].orientationSelectionModel;
            orientations.qml_selectCard(orientations.cardList[2]);
            steps[6].tiltAngle=12.5;
            steps[7].useSupports=true;
            steps[7].density=0.75;
            verify(controller.qml_shouldReapplyPreset(),"new_preset_requests_application");
            controller.qml_saveJobSetupSelections();
            original=Presets.Registry.getWorkingPreset();
            verify(original && original.name === "Dental α" && original.templateId === defaults[0].id
                && Presets.Registry.isCustomPreset(original.id),"new_preset_saved");
            verify(original.data.ModelSettings.orientation.tilt_user_deg[1] === 12.5
                && original.data.ModelSettings.support_settings.density === 0.75,"edited_settings_saved");
            verify(Presets.Registry.getCustomPresets().length === 1 && project() === projectBefore,"creating_preserves_project");

            phase="reenter";
            entered=controllerComponent.createObject(check,{
                pluginManager:Plugins.Manager,printSettingsRegistry:Settings.Registry,materialRegistry:Materials.Registry,
                presetsRegistry:Presets.Registry,printerListProvider:Plugins.Manager.printersListProvider,
                printerListModelForPrinterTypeSelector:controller.printerListModelForPrinterTypeSelector,
                printer:Native.ProjectInfo.activePrinter,materialSceneKnobs:Native.ProjectInfo.activeKnobs.material_Scene
            });
            verify(entered,"reentry_controller_created");
            entered.qml_initializeSelections();
            verify(entered.titleText === "" && !entered.showPresetTextField && entered.stepList[0].visible
                && entered.stepList[6].visible && entered.stepList[7].visible,"working_preset_restored_in_apply_mode");
            verify(entered.materialCode === controller.materialCode && Math.abs(entered.stepList[6].tiltAngle-12.5)<0.00001
                && entered.stepList[7].useSupports && entered.stepList[7].density === 0.75,"working_selections_restored_after_bindings");
            verify(!entered.qml_shouldReapplyPreset(),"unchanged_preset_does_not_request_reapply");

            phase="edit";
            entered.qml_requestEditPreset(original);
            verify(entered.titleText === "Edit Preset" && entered.confirmButtonText === "Save & Apply"
                && entered.showPresetTextField && entered.presetTextFieldValue === "Dental α","edit_mode");
            entered.presetTextFieldValue="Dental β";
            entered.qml_saveJobSetupSelections();
            const updated=Presets.Registry.findCustomPreset(original.id);
            verify(updated && updated.id === original.id && updated.name === "Dental β"
                && Presets.Registry.getCustomPresets().length === 1 && original.name === "Dental α","edit_replaces_atomically_and_preserves_snapshots");
            verify(project() === projectBefore,"editing_preserves_project");

            phase="template_category";
            const clone=presetFactory.resolve(defaults[2].data);
            verify(clone && clone.succeeded(),"independent_template_snapshot");
            controller.qml_requestAddPresetFromTemplate(clone.value());
            verify(steps[6].orientationSelectionModel.cardList[1].description.startsWith("Print splints vertically."),"splint_category_uses_template_identity");
            controller.qml_requestAddPresetFromTemplate(defaults[0]);
            verify(steps[6].orientationSelectionModel.cardList[1].description.startsWith("Print models vertically."),"model_category_restored");

            phase="custom_profile";
            const customProfile=entered.printSetting.qml_copyAndMakeCustom();
            customProfile.name="Dental custom profile";
            verify(catalog.storeProfile(catalog.sourceTabs[0],customProfile) === "","native_custom_profile_stored");
            const customData=JSON.parse(JSON.stringify(updated.data));
            customData.id="{8740e77a-5d65-4b81-a6b2-5673f8ccb244}";
            customData.name="Dental custom preset";
            customData.GlobalSettings.material={uuid:String(customProfile.id)};
            const draft=presetFactory.resolve(customData);
            verify(draft && draft.succeeded(),"native_custom_profile_resolved");
            entered.qml_requestEditPreset(draft.value());
            verify(entered.printSetting.source === 1,"custom_profile_selected");
            entered.qml_saveJobSetupSelections();
            const customWorking=Presets.Registry.getWorkingPreset();
            verify(customWorking && customWorking.id === customData.id
                && String(customWorking.data.GlobalSettings.material.uuid) === String(customProfile.id)
                && customWorking.qml_getPrintSetting().source === 1,"custom_uuid_survives_in_memory_preset_save");
            verify(project() === projectBefore,"custom_profile_edit_preserves_project");

            phase="original_workflow";
            const component=Qt.createComponent("qrc:/qt/qml/UI/JobSetup/DentalJobSetupWorkflow.qml");
            verify(component.status === Component.Ready,"original_workflow_compiles");
            workflow=component.createObject(check,{manageDevicesAction:action,downloadLogsAction:action,
                downloadHistoryAction:action,uploadDiagnosticPrintAction:action});
            verify(workflow,"original_workflow_constructs");
            workflow.running=true;
            settle.start();
        } catch(error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 500
        onTriggered: {
            try {
                verify(workflow.running && workflow.view,"original_workflow_enters_job_setup");
                verify(project() === projectBefore,"workflow_entry_preserves_project");
                workflow.view.parent=check.contentItem;
                workflow.view.width=check.width;
                workflow.view.height=check.height;
                workflow.view.opacity=1;
                workflow.view.jobSetupController.qml_requestEditPreset(Presets.Registry.getWorkingPreset());
                render.start();
            } catch(error) { fail(error); }
        }
    }
    readonly property Timer render: Timer {
        interval: 250
        onTriggered: {
            try {
                phase="original_edit_view";
                const labels=[];
                texts(workflow.view,labels);
                verify(labels.includes("Edit Preset") && labels.includes("Save & Apply"),"original_edit_view_renders");
                const args=Qt.application.arguments;
                const output=args.indexOf("--screenshot");
                if (output < 0) { Qt.exit(0); return; }
                verify(check.contentItem.grabToImage(result=>{
                    try { verify(result.saveToFile(args[output+1]),"screenshot_saved"); Qt.exit(0); }
                    catch(error) { fail(error); }
                }),"screenshot_started");
            } catch(error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer {
        interval:120000
        running:true
        onTriggered:fail("deadline")
    }
}
