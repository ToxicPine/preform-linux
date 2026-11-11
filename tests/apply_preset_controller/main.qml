import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import Presets 1.0 as Presets
import UI 1.1 as UI
import UI.Base as Base
import NativeApplyPresetFixture 1.0 as Fixtures

Window {
    id: check
    width: 1500
    height: 1000
    visible: true
    readonly property var applicationWindow: check
    readonly property Fixtures.ApplyPresetFixture fixture: Fixtures.ApplyPresetFixture {}
    readonly property Base.Action action: Base.Action {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property UI.ApplyPresetController controller: UI.ApplyPresetController {
        presetsRegistry: Presets.Registry
        printer: Native.ProjectInfo.activePrinter
    }
    property int changed: 0
    property int selected: 0
    property var modal
    property var snapshot
    property string phase: "initial"
    property var observations: ({})
    Connections {
        target: controller
        function onModelDataChanged() { check.changed++; }
        function onPresetSelectionChanged() { check.selected++; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"apply_preset_controller",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0, observations}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            const args=Qt.application.arguments;
            const root=args[args.indexOf("--test-root")+1];
            verify(fixture.save(controller,root+"controller.json"),"metadata_saved");
            verify(controller.presets.length === 0 && controller.selectedPreset === null && controller.modelData.length === 0,
                   "empty_picker");
            verify(controller.printer === Native.ProjectInfo.activePrinter,"native_printer_retained");
            const templates=controller.templates;
            verify(templates.length > 0 && templates.every(p=>p.machineType === "FRMB-3-0"),"form3b_hints");
            verify(controller.presetCompatiblePrinterTypes.length === 0,"empty_compatibility");
            controller.selectedPreset=templates[0];
            verify(selected === 1 && controller.presetCompatiblePrinterTypes.length > 0,"selected_template_compatibility");
            controller.selectedPreset=templates[0];
            verify(selected === 1 && !fixture.selectionIsNull(controller),"equal_pointer_silent");
            fixture.destroySelection(controller);
            observations={selectionNull:fixture.selectionIsNull(controller),selectionSignals:selected};
            // The original QPointer clears without a property notification;
            // inspect through Qt rather than a cached QML property lookup.
            verify(fixture.selectionIsNull(controller) && selected === 1,"destroyed_selection_cleared_silently");
            observations={};

            phase="queue";
            controller.qml_addModelPaths(["file:///tmp/arch.scan.stl", "file:///tmp/job.FORM", "file:///tmp/ignored.txt", "file:///tmp/arch.scan.stl"]);
            snapshot=controller.modelData;
            verify(changed === 1 && snapshot.length === 3,"supported_files_keep_duplicates");
            verify(snapshot[0].displayName === "arch.scan" && !snapshot[0].isLoaded
                && snapshot[1].displayName === "job" && snapshot[1].path.toString().endsWith("job.FORM"),"queued_fields");
            controller.qml_deleteModel(snapshot[0]);
            verify(changed === 2 && controller.modelData.length === 2 && snapshot.length === 3,"remove_first_snapshot_safe");
            controller.qml_deleteModel(snapshot[0]);
            verify(changed === 3 && controller.modelData.length === 1,"remove_second_duplicate");
            controller.qml_deleteModel(snapshot[0]);
            verify(changed === 4 && controller.modelData.length === 1,"missing_path_still_notifies");
            controller.qml_addModelPaths([]);
            verify(changed === 5,"empty_add_notifies");
            const loaded=controller.modelData[0];
            loaded.isLoaded=true;
            controller.qml_deleteModel(loaded);
            verify(changed === 5 && controller.modelData.length === 1,"loaded_delete_rejected");

            phase="working";
            const defaults=Presets.Registry.getDefaultPresets();
            const data=JSON.parse(JSON.stringify(defaults[0].data));
            data.id="{41e6db76-6008-48a9-a0c3-d118835d918b}";
            data.templateId=defaults[0].id;
            data.name="Picker preset";
            const saved=Presets.Registry.saveCustomPreset(data);
            verify(saved.succeeded(),"custom_saved");
            const savedPreset=saved.value();
            Presets.Registry.setWorkingPreset(savedPreset);
            controller.qml_selectWorkingPreset();
            verify(controller.selectedPreset && controller.selectedPreset.id === data.id && controller.presets.length === 1,
                "working_custom_selected");
            controller.qml_tryPreselectingPreset(Native.ProjectInfo.scene);
            verify(controller.selectedPreset.id === data.id,"existing_selection_preserved");

            phase="preselect";
            verify(commands.changePrintSetting(0,defaults[1].qml_getPrintSetting()),"scene_profile_setup");
            const profile=Native.ProjectInfo.activePrintSetting;
            const profileId=String(profile.id);
            const matching=JSON.parse(JSON.stringify(defaults[1].data));
            matching.id="{41e6db76-6008-48a9-a0c3-d118835d918c}";
            matching.name="Matching scene material";
            const matched=Presets.Registry.saveCustomPreset(matching);
            verify(matched.succeeded(),"matching_custom_saved");
            const matchedPreset=matched.value();
            controller.selectedPreset=null;
            controller.qml_tryPreselectingPreset(Native.ProjectInfo.scene);
            verify(controller.selectedPreset && controller.selectedPreset.id === matching.id,"scene_material_preselected");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === profileId,"preselection_preserves_scene");

            phase="original_modal";
            const component=Qt.createComponent("qrc:/lib/UI/qml/UI/DentalPresets/DentalPresetModal.qml");
            verify(component.status === Component.Ready,"original_modal_ready");
            modal=component.createObject(check.contentItem,{
                width:check.width,height:check.height,manageDevicesAction:action,
                presets:controller.presets,selectedPreset:controller.selectedPreset,
                presetCompatiblePrinterTypes:controller.presetCompatiblePrinterTypes,
                selectedPrinter:controller.printer,modelData:controller.modelData,
                showPresetHints:false,sceneHasModels:false
            });
            verify(modal !== null,"original_modal_created");
            Qt.callLater(()=>{
                try {
                    controller.qml_deletePreset(savedPreset);
                    verify(controller.presets.length === 1,"first_custom_deleted");
                    controller.qml_deletePreset(matchedPreset);
                    verify(controller.presets.length === 0,"custom_deleted");
                    Qt.exit(0);
                } catch(error) { fail(error); }
            });
        } catch(error) { fail(error); }
    })
}
