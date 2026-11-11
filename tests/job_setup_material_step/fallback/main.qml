import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_step_fallback",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function machine(id) {
        for (const value of Plugins.Manager.machineTypes) {
            const identity = resolver.machineIdentifier(value);
            if (identity.machine_type_id === id && identity.required_capabilities.length === 0) return value;
        }
        throw "native_machine_model_missing";
    }
    function resolve(id, code) {
        const row = resolver.availableProfiles(machine(id)).find(value => value.versionedMaterialCode === code);
        verify(row && resolver.error === "", "native_fallback_catalog_entry");
        const profile = Settings.Registry.qml_findPrintSetting(row.id);
        verify(profile, "native_fallback_profile");
        return profile;
    }
    function selected(model, code, reason) {
        verify(model && factory.error === "" && factory.selectedMaterialCode(model) === code, reason);
    }
    onTriggered: {
        try {
            const before = String(Native.ProjectInfo.activePrintSetting.id);
            const form3 = machine("FORM-3-1");
            const form4 = machine("FORM-4-0");
            // V99 deliberately represents an unavailable version; family and
            // available V1/V2 identities come from the real SDK profiles.
            const blue = resolve("FORM-3-1", "FLDRBL01");
            const grey = resolve("FORM-3-1", "FLDRGR02");
            verify(blue.materialName === grey.materialName && blue.materialName === "Draft", "native_alias_family");
            const unavailable = {materialName: blue.materialName, versionedMaterialCode: "FLDRGR99"};
            selected(factory.materialCatalog(form3, false, unavailable), grey.versionedMaterialCode,
                "unavailable_version_uses_newest_native_family_version_without_history");
            Settings.Registry.qml_setLastUsedPrintSetting(blue.baseMaterial.material_Scene);
            selected(factory.materialCatalog(form3, false, unavailable), blue.versionedMaterialCode,
                "native_remembered_version_precedes_newest_family_version");
            selected(factory.materialCatalog(form3, false, {materialName: grey.materialName, versionedMaterialCode: grey.versionedMaterialCode}),
                grey.versionedMaterialCode, "compatible_incoming_version_precedes_history");
            const white4 = resolve("FORM-4-0", "FLGPWH05");
            const white3 = resolve("FORM-3-1", "FLGPWH41");
            Settings.Registry.qml_setLastUsedPrintSetting(white4.baseMaterial.material_Scene);
            selected(factory.materialCatalog(form3, false, {materialName: white4.materialName, versionedMaterialCode: white4.versionedMaterialCode}),
                white3.versionedMaterialCode, "incompatible_remembered_version_uses_newest_compatible_family_version");
            const step = factory.materialStep(form4, white4.versionedMaterialCode, false, ["General Purpose"], 2);
            selected(step, white4.versionedMaterialCode, "initial_native_material_step");
            verify(factory.configureMaterialStep(step, form3, white4.versionedMaterialCode, false, ["General Purpose"], 2),
                "cross_machine_configuration");
            selected(step, white3.versionedMaterialCode, "step_retains_name_when_incoming_code_becomes_incompatible");
            const stable = step.materialSelectionModel;
            verify(!factory.configureMaterialStep(step, form3, {materialName: "White", versionedMaterialCode: grey.versionedMaterialCode}, false, [], 2)
                && factory.error === "InconsistentMaterialSelectionIdentity" && step.materialSelectionModel === stable,
                "inconsistent_name_and_code_rejected_transactionally");
            for (const invalid of [null, 4, {}, {materialName: "Draft"}, {materialName: "", versionedMaterialCode: "FLDRGR02"},
                {materialName: 4, versionedMaterialCode: "FLDRGR02"}]) {
                verify(factory.materialCatalog(form3, false, invalid) === null && factory.error === "InvalidMaterialSelectionIdentity",
                    "invalid_material_identity_rejected");
            }
            const defaults = factory.defaultMaterialProfile(form3);
            selected(factory.materialCatalog(form3, false, {materialName: "Absent native family fixture", versionedMaterialCode: "ABSENT99"}),
                defaults.versionedMaterialCode, "unavailable_family_uses_native_global_default");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === before, "fallback_queries_preserve_active_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
