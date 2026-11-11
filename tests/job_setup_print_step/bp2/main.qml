import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings

QtObject {
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    property string machineId: ""
    property string phase: "initial"
    function verify(condition, code) { if (!condition) throw code; }
    function data(profile) { return profile.qml_reduceToKnobs().getKeyValuePairs(); }
    function base(profile) { return profile.baseMaterial.getKeyValuePairs(); }
    function overrides(profile) { return JSON.stringify(profile.qml_getPublicFieldKnobOverrides()); }
    function checkMachine(machine) {
        const identifier = resolver.machineIdentifier(machine);
        machineId = identifier.machine_type_id;
        phase = "native_profile";
        const candidates = resolver.availableProfiles(machine).filter(value => value.source === 0
            && !value.isAdaptiveThickness && value.layerThicknessAsDouble === 0.1);
        verify(candidates.length > 0, "native_bp2_profiles");
        const source = Settings.Registry.qml_findPrintSetting(candidates[0].id);
        verify(source && source.qml_supportsMachineTypeModel(machine), "native_bp2_source");
        identifier.versioned_material_code = source.versionedMaterialCode;
        identifier.layer_thickness_mm = source.layerThicknessAsDouble;
        const capabilities = factory.printerCapabilities(machine);
        verify(capabilities.bp2_supported, "native_bp2_capability");
        const config = Object.assign({}, capabilities, {minimize_seamline: true,
            job_label_enabled: false, bp2_optimized: false, timelapse_enabled: false,
            show_descriptions: true, download_url: ""});
        const sourceBase = JSON.stringify(base(source));
        const sourceData = JSON.stringify(data(source));
        const step = factory.printSettings(identifier, source, config, 4);
        verify(step && factory.error === "", "native_bp2_step");
        const disabled = factory.updatedPrintSetting(step);
        verify(disabled && JSON.stringify(base(disabled)) === sourceBase, "bp2_disabled_preserves_base");
        phase = "bp2_enabled";
        step.bp2Optimized = true;
        const updated = factory.updatedPrintSetting(step);
        verify(updated && factory.error === "", "native_bp2_application");
        const expected = base(source);
        // Independently recovered desktop default-range upper bound for this SDK.
        expected.Material_Supports.raftThickness_mm = 3.0;
        verify(JSON.stringify(base(updated)) === JSON.stringify(expected), "bp2_changes_only_base_raft_thickness");
        verify(data(updated).Material_Supports.raftThickness_mm === 3.0, "bp2_effective_raft_thickness");
        verify(String(updated.id) === String(source.id) && updated.name === source.name
            && updated.description === source.description && updated.version === source.version,
            "bp2_preserves_profile_identity");
        verify(JSON.stringify(base(source)) === sourceBase && JSON.stringify(data(source)) === sourceData
            && source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "bp2_preserves_source_and_registry");
        verify(factory.updatedPrintSetting(step).qml_equalTo(updated), "bp2_repeated_application_is_stable");
        step.bp2Optimized = false;
        verify(JSON.stringify(base(factory.updatedPrintSetting(step))) === sourceBase, "bp2_toggle_restores_selected_profile");
        phase = "custom_fields";
        const custom = source.qml_copyAndMakeCustom();
        custom.name = "BP2 λ";
        custom.description = "Native BP2 field reset fixture";
        const fields = custom.publicFields;
        const thickness = fields.find(value => value.categoryKey === "Core_Scene" && value.key === "layer_thickness");
        verify(thickness, "native_bp2_custom_thickness_field");
        const value = thickness.value;
        value.booleanValue = false;
        value.doubleValue = 0.075;
        thickness.value = value;
        custom.qml_setPublicFields(fields);
        verify(custom.layerThicknessAsDouble === 0.075, "native_bp2_custom_thickness");
        const customOverrides = overrides(custom);
        const customBase = JSON.stringify(base(custom));
        verify(factory.configurePrintSettings(step, identifier, custom, config, 4), "native_bp2_custom_selection");
        verify(factory.updatedPrintSetting(step).layerThicknessAsDouble === 0.075,
            "bp2_disabled_retains_custom_override");
        step.bp2Optimized = true;
        const reset = factory.updatedPrintSetting(step);
        verify(reset && reset.layerThicknessAsDouble === source.layerThicknessAsDouble,
            "bp2_resets_public_fields_from_native_base");
        const expectedReset = custom.qml_copyAndMakeCustom();
        expectedReset.qml_resetPublicFieldsFromMaterial();
        verify(overrides(reset) === overrides(expectedReset), "bp2_uses_native_public_field_reset");
        verify(reset.name === custom.name && reset.description === custom.description
            && String(reset.id) === String(custom.id), "bp2_preserves_custom_metadata");
        verify(custom.layerThicknessAsDouble === 0.075 && overrides(custom) === customOverrides
            && JSON.stringify(base(custom)) === customBase, "bp2_preserves_custom_source");
        step.bp2Optimized = false;
        verify(factory.updatedPrintSetting(step).layerThicknessAsDouble === 0.075,
            "bp2_disabled_restores_custom_override");
        const unsupported = Object.assign({}, config, {bp2_supported: false, bp2_optimized: true});
        verify(factory.configurePrintSettings(step, identifier, custom, unsupported, 4), "unsupported_bp2_configuration");
        verify(factory.updatedPrintSetting(step).layerThicknessAsDouble === 0.075
            && JSON.stringify(base(factory.updatedPrintSetting(step))) === customBase,
            "unsupported_bp2_does_not_mutate_profile");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const active = Native.ProjectInfo.activePrintSetting;
            const activeId = String(active.id);
            let count = 0;
            for (const machine of Plugins.Manager.machineTypes) {
                const identifier = resolver.machineIdentifier(machine);
                if (identifier.machine_type_id === "FORM-3-1" || identifier.machine_type_id === "FRMB-3-0") {
                    checkMachine(machine);
                    ++count;
                }
            }
            verify(count === 2, "bp2_machine_coverage");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId
                && Native.ProjectInfo.activePrintSetting.qml_equalTo(active), "bp2_preserves_active_scene");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_step_bp2",
                code: typeof error === "string" ? error : "qml_exception", phase: phase,
                machine: machineId, factoryCode: factory.error,
                line: typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    })
}
