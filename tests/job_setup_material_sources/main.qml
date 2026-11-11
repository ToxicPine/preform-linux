import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string machineId: ""
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_sources",
            code: typeof error === "string" ? error : "qml_exception", machine: machineId, factoryCode: factory.error,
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
    onTriggered: {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            verify(factory.materialSources(null).length === 0 && factory.error === "ExpectedMachineTypeModel",
                "reject_null_machine_source");
            verify(factory.materialSources("FORM-4-0").length === 0 && factory.error === "ExpectedMachineTypeModel",
                "reject_string_machine_source");
            const cases = [
                {id: "FORM-4-0", count: 62, code: "FLGPBK05", base: "FLGPBK", name: "Black", group: "", absent: "FLGPWH41"},
                {id: "FORM-3-1", count: 151, code: "FLGPWH41", base: "FLGPWH", name: "White", group: "", absent: "FLGPWH05"},
                {id: "FS30-1-0", count: 17, code: "FLP12G01", base: "FLP12G", name: "Nylon 12", group: "", absent: "FLGPBK05"},
                {id: "FRMB-3-0", count: 206, code: "FLDBLP01", base: "FLDBLP", name: "Denture Base LP", group: "Denture Base", absent: "FLGPBK05"}
            ];
            for (const entry of cases) {
                machineId = entry.id;
                const model = machine(entry.id);
                const rows = factory.materialSources(model);
                verify(factory.error === "" && rows.length === entry.count, "native_machine_filtered_material_count");
                verify(rows.every(row => typeof row.baseCode === "string" && row.baseCode.length > 0
                    && typeof row.group === "string" && typeof row.materialName === "string"
                    && row.materialName.length > 0 && row.versionedMaterialCode.length > 0
                    && row.machineTypeId.length > 0 && row.requiredCapabilities !== undefined), "owning_typed_source_metadata");
                const selected = rows.find(row => row.versionedMaterialCode === entry.code);
                verify(selected && selected.baseCode === entry.base && selected.materialName === entry.name && selected.group === entry.group,
                    "native_base_identity_and_material_name");
                verify(!rows.some(row => row.versionedMaterialCode === entry.absent), "incompatible_material_version_excluded");
                const profiles = resolver.availableProfiles(model);
                verify(profiles.every(profile => typeof profile.baseCode === "string" && profile.baseCode.length > 0
                    && typeof profile.group === "string"), "compatible_profiles_preserve_native_material_identity");
                for (const row of rows) {
                    const matching = profiles.filter(profile => profile.versionedMaterialCode === row.versionedMaterialCode);
                    verify(matching.every(profile => profile.baseCode === row.baseCode && profile.group === row.group),
                        "profile_and_registry_identity_agree");
                }
                const defaultProfile = factory.defaultMaterialProfile(model);
                verify(defaultProfile && factory.error === "", "native_first_available_default");
                verify(defaultProfile.qml_supportsMachineTypeModel(model)
                    && profiles.some(profile => String(profile.id) === String(defaultProfile.id)),
                    "default_is_compatible_catalog_member");
                const repeatedDefault = factory.defaultMaterialProfile(model);
                verify(repeatedDefault && String(repeatedDefault.id) === String(defaultProfile.id), "stable_native_default");
                const supported = new Set(profiles.map(profile => profile.versionedMaterialCode));
                verify(rows.every(row => supported.has(row.versionedMaterialCode)), "source_versions_have_compatible_native_profiles");
                const first = JSON.stringify(rows[0]);
                rows[0].baseCode = "Changed local copy";
                rows[0].group = "Changed local group";
                verify(JSON.stringify(factory.materialSources(model)[0]) === first, "source_snapshot_order_and_copy_isolation");
            }
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "source_queries_preserve_active_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
