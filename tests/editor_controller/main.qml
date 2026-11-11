import QtQml
import PrintSettings 1.0 as Settings
import PreFormPluginManager 1.0 as Plugins
import LibPreForm.Native 1.0 as Native
import NativeEditorControllerFixture 1.0 as Fixtures
Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorController controller: Native.PrintSettingsEditorController {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog {registry:Settings.Registry}
    readonly property Fixtures.ContractFixture fixture: Fixtures.ContractFixture {}
    property string phase: "initial"
    function argument(key) {return Qt.application.arguments[Qt.application.arguments.indexOf(key)+1];}
    function path(name) {return argument("--test-root")+name;}
    function verify(value, code) {if(!value) throw code;}
    onTriggered: {
      try {
        const profile=resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1}).qml_copyAndMakeCustom();
        profile.name="Public controller λ";
        const machine=Plugins.Manager.qml_createMachineTypeModel(profile.machineTypeIdAndCapabilities);
        const algorithm=Plugins.Manager.qml_getMaterialFactory(machine).qml_makeAlgorithmProfile(profile.qml_reduceToKnobs(),machine,Settings.AlgorithmProfileType.SupportGeneration);
        const mode=argument("--mode");
        if(mode==="reject_private") {controller.qml_editPrivateFields(profile);return;}
        if(mode==="reject_algorithm") {controller.qml_editAlgorithmProfilePrivateFields(profile,algorithm);return;}
        verify(fixture.save(controller,path("contract.json")),"public_contract_saved");
        controller.qml_editPrivateFields(null);
        controller.qml_editAlgorithmProfilePrivateFields(null,null);
        verify(controller.qml_getImportConflictType(path("missing.fps"))===Native.PrintSettingsEditorController.NoConflict
            && fixture.discard(controller,path("missing.fps")),"typed_enum_and_discarded_returns");
        verify(controller.qml_addConfigurableSourceDir(path("library"))==="Not initialized","original_unconfigured_directory_diagnostic");
        controller.printSettingsRegistry=Settings.Registry;
        controller.printSettingsApi=Settings.API;
        const mine=controller.sourceTabs[0];
        phase="save";
        controller.qml_selectSourceTab(controller.sourceTabs[1]);
        controller.qml_editPublicFields(profile);
        controller.qml_applyPrintSettingOnExit(profile);
        verify(controller.qml_savePrintSetting(profile)===undefined && controller.isSelecting
            && controller.selectedSourceTab.qml_equals(mine) && catalog.profiles(mine).length===1,"original_void_save_and_source_policy");
        phase="export_import";
        verify(controller.qml_exportPrintSetting(path("profile.fps"),profile)===undefined
            && controller.qml_exportPrintSettingClearingPublicFields(path("cleared.fps"),profile)===undefined,"original_void_exports");
        verify(controller.qml_getImportErrorMessage(path("profile.fps"))===""
            && controller.qml_getImportConflictType(path("profile.fps"))===Native.PrintSettingsEditorController.NoConflict
            && !controller.qml_doesPrintSettingConflict(path("profile.fps"))
            && controller.qml_getImportConflictContent(path("profile.fps")).title!==undefined,"original_native_queries");
        profile.description="Updated public metadata";
        controller.qml_savePrintSetting(profile);
        verify(controller.qml_getImportConflictType(path("profile.fps"))===Native.PrintSettingsEditorController.GenericConflict
            && controller.qml_doesPrintSettingConflict(path("profile.fps"))
            && controller.qml_getImportKnobWarnings(path("profile.fps")).length===0,"nonzero_enum_and_typed_warning_list");
        controller.qml_importPrintSetting(path("profile.fps"));
        controller.qml_importAsCopy(path("profile.fps"));
        controller.qml_clearImportCache();
        verify(catalog.profiles(mine).length===2,"original_void_imports");
        phase="algorithms";
        controller.qml_editPublicFields(profile);
        verify(controller.qml_saveAlgorithmProfile(profile,algorithm)===undefined && profile.algorithmProfiles.length===1
            && controller.isSelecting && controller.printSettingToApplyOnExit.algorithmProfiles.length===1,"original_void_algorithm_save");
        controller.qml_editPublicFields(profile);
        controller.qml_eraseAlgorithmProfile(profile,algorithm);
        verify(profile.algorithmProfiles.length===0 && controller.isEditingPublicFields
            && controller.printSettingToApplyOnExit.algorithmProfiles.length===1,"original_void_algorithm_erase");
        phase="erase";
        controller.qml_erasePrintSetting(profile);
        const remaining=catalog.profiles(mine);
        verify(remaining.length===1 && controller.selectedPrintSetting===null,"original_void_single_erase");
        controller.qml_eraseCustomPrintSettings([remaining[0].id]);
        verify(catalog.profiles(mine).length===0,"original_void_bulk_erase");
        controller.qml_cancelEditing();
        verify(controller.qml_addConfigurableSourceDir(path("library"))==="" && controller.sourceTabs.length===3,"public_directory_add_and_notification");
        const folder=controller.sourceTabs[2];
        verify(controller.qml_syncSourceTab(folder)===undefined && controller.qml_removeSourceTab(folder)===undefined
            && controller.sourceTabs.length===2,"public_void_directory_sync_and_removal");
        controller.qml_openSourceTab(mine);
        controller.qml_syncSourceTab(mine);
        controller.qml_removeSourceTab(mine);
        phase="errors";
        controller.qml_exportPrintSetting("https://invalid.example/profile.fps",profile);
        controller.qml_importPrintSetting(path("missing.fps"));
        verify(controller.isSelecting,"expected_errors_do_not_terminate_controller");
        Qt.exit(0);
      } catch(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_controller",phase,
            code:typeof error==="string"?error:"qml_exception",line:typeof error==="string"?0:error.lineNumber||0}));
        Qt.exit(1);
      }
    }
}
