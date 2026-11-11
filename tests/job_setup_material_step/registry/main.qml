import QtQml
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import Task 1.0 as Task
import UI.JobSetup 1.0 as Job

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    property Job.SelectMaterialStep step
    property Job.MaterialSelectionModel oldModel
    property var machine
    property var task
    property var custom
    property int replacements: 0
    property int changes: 0
    property int phase: 0
    property string activeId
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_step_registry",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error, phase: phase,
            replacements: replacements, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "native_custom_profile_stored");
            verify(replacements > 0 && changes === 0 && step.materialSelectionModel !== oldModel,
                "native_registry_signal_refreshes_material_catalog");
            verify(oldModel.listModels.length > 0 && factory.selectedMaterialCode(step) === "FLGPBK05",
                "registry_refresh_retains_old_model_and_selection");
            const rows = resolver.availableProfiles(machine);
            verify(resolver.error === "" && rows.some(row => String(row.id) === String(custom.id) && row.source === 1),
                "custom_setting_in_compatible_native_catalog");
            if (phase === 0) {
                verify(step.materialSelectionModel.listModels.length === oldModel.listModels.length,
                    "custom_setting_does_not_duplicate_material_card");
                verify(step.materialSelectionModel.listModels.filter(card => card.title === "Black").every(card => !card.isCustom),
                    "official_material_stays_official_with_custom_settings");
                oldModel = step.materialSelectionModel;
                const profile = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                    versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
                custom = profile.qml_copyAndMakeCustom();
                custom.name = "Open catalog registry λ";
                const fields = custom.publicFields;
                const open = fields.find(field => field.categoryKey === "Core_Scene" && field.key === "open_material_enabled");
                verify(open, "native_open_material_field");
                open.value = true;
                custom.qml_setPublicFields(fields);
                verify(custom.isOpenMaterial && custom.versionedMaterialCode !== "FLGPBK05", "native_open_material_identity");
                phase = 1;
                store();
            } else {
                const catalog = step.materialSelectionModel;
                const family = catalog.listModels.find(card => card.title === custom.materialName);
                verify(family, "stored_open_material_family_is_visible");
                for (const version of family.versionModels) {
                    catalog.qml_selectVersion(family, version);
                    if (factory.selectedMaterialCode(step) === custom.versionedMaterialCode) break;
                }
                verify(factory.selectedMaterialCode(step) === custom.versionedMaterialCode,
                    "stored_open_material_version_is_selectable");
                verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "registry_workflow_preserves_scene");
                Qt.exit(0);
            }
        } catch (error) { fail(error); }
    }
    function store() {
        task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
        verify(task, "native_store_task_created");
        task.returning.connect(stored);
        task.start();
    }
    onTriggered: {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            machine = Plugins.Manager.machineTypes.find(value => {
                const id = resolver.machineIdentifier(value);
                return id.machine_type_id === "FORM-4-0" && id.required_capabilities.length === 0;
            });
            verify(machine, "native_machine_model");
            step = factory.materialStep(machine, "FLGPBK05", false, ["General Purpose", "Other"], 2);
            verify(step && factory.error === "", "native_material_step");
            oldModel = step.materialSelectionModel;
            step.materialSelectionModelChanged.connect(() => ++replacements);
            step.selectionChanged.connect(() => ++changes);
            const profile = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            custom = profile.qml_copyAndMakeCustom();
            custom.name = "Material catalog registry λ";
            store();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
