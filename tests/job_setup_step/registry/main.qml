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
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    property Job.LayerThicknessStep step
    property Job.LayerThicknessSelectionModel original
    property var custom
    property var task
    property var keys: []
    property var fieldDiagnostic: ({})
    property int replacements: 0
    property int changes: 0
    property int phase: 0
    property string activeId
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_step_registry",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            replacements: replacements, changes: changes, fieldKeys: keys, field: fieldDiagnostic, factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            phase = 2;
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "store_custom_thickness");
            settle.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            let machine = null;
            for (const value of Plugins.Manager.machineTypes) {
                const id = resolver.machineIdentifier(value);
                if (id.machine_type_id === "FORM-4-0" && id.required_capabilities.length === 0) machine = value;
            }
            verify(machine, "native_machine_model");
            step = factory.thickness(machine, "FLGPBK05", 0.05, 3);
            verify(step && factory.error === "", "native_thickness_step");
            original = step.layerThicknessSelectionModel;
            step.layerThicknessSelectionModelChanged.connect(() => ++replacements);
            step.selectionChanged.connect(() => ++changes);
            const source = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.025});
            verify(source, "native_source_profile");
            custom = source.qml_copyAndMakeCustom();
            custom.name = "Custom thickness λ";
            const fields = custom.publicFields;
            keys = fields.map(value => value.categoryKey + "/" + value.key);
            const field = fields.find(value => value.categoryKey === "Core_Scene" && value.key === "layer_thickness");
            verify(field, "native_layer_thickness_field");
            fieldDiagnostic = {before: field.qml_formatAsSerializedJson(field.value)};
            const value = field.value;
            value.booleanValue = false;
            value.doubleValue = 0.075;
            field.value = value;
            custom.qml_setPublicFields(fields);
            fieldDiagnostic.after = custom.layerThicknessAsDouble;
            verify(custom.layerThicknessAsDouble === 0.075 && !custom.isAdaptiveThickness,
                "native_custom_layer_thickness");
            phase = 1;
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
            verify(task, "native_custom_store_task");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 300
        onTriggered: {
            try {
                check.verify(check.replacements > 0 && check.step.layerThicknessSelectionModel !== check.original,
                    "native_registry_change_refreshes_step");
                check.verify(check.original.cardList.length === 3
                    && check.step.layerThicknessSelectionModel.cardList.length === 4,
                    "custom_thickness_added_to_original_choices");
                const card = check.step.layerThicknessSelectionModel.cardList.find(value => value.title.startsWith("0.075"));
                check.verify(card && check.factory.selectedThickness(check.step) === 0.05 && check.changes === 0,
                    "registry_refresh_preserves_selection");
                check.step.layerThicknessSelectionModel.qml_selectCard(card);
                check.verify(check.factory.selectedThickness(check.step) === 0.075 && check.changes === 1,
                    "new_native_custom_thickness_is_selectable");
                check.original.qml_selectCard(check.original.cardList[0]);
                check.verify(check.factory.selectedThickness(check.step) === 0.075 && check.changes === 1,
                    "retained_model_does_not_control_updated_step");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "registry_refresh_preserves_active_scene");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
