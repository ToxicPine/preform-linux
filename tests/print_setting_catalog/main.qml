import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property int phase: 0
    property int rows: 0
    function verify(condition, code) { if (!condition) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        verify(index >= 0 && index + 1 < args.length, "missing_argument");
        return args[index + 1];
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "print_setting_catalog",
            code: typeof error === "string" ? error : "qml_exception", phase: phase, rows: rows,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const machineId = argument("--machine");
            const capabilities = JSON.parse(argument("--capabilities"));
            const before = String(Native.ProjectInfo.activePrintSetting.id);
            verify(resolver.availableProfiles(null).length === 0
                && resolver.error === "ExpectedMachineTypeModel", "reject_null_machine");
            verify(resolver.availableProfiles(machineId).length === 0
                && resolver.error === "ExpectedMachineTypeModel", "reject_string_machine");
            const machines = Plugins.Manager.machineTypes;
            let machine = null;
            for (let i = 0; i < machines.length; ++i) {
                const id = resolver.machineIdentifier(machines[i]);
                if (id.machine_type_id === machineId
                    && JSON.stringify(id.required_capabilities) === JSON.stringify(capabilities))
                    machine = machines[i];
            }
            verify(machine !== null, "native_machine_model");
            phase = 1;
            const profiles = resolver.availableProfiles(machine);
            rows = profiles.length;
            verify(profiles.length > 0 && resolver.error === "", "native_compatible_profiles");
            const ids = new Set();
            const fields = ["version", "name", "description", "materialName", "materialNameWithVersion",
                "materialCode", "versionedMaterialCode", "versionString", "materialIconColor", "printSettingCode",
                "layerThicknessAsString", "layerThicknessAsDouble", "isAdaptiveThickness", "isOpenMaterial",
                "requiresRevalidation", "source"];
            for (let i = 0; i < profiles.length; ++i) {
                const entry = profiles[i];
                const id = String(entry.id);
                verify(id.length > 30 && !ids.has(id), "unique_native_identity");
                ids.add(id);
                verify(entry.materialName.length > 0 && entry.versionedMaterialCode.length > 0
                    && Number.isFinite(entry.layerThicknessAsDouble)
                    && (entry.isAdaptiveThickness || entry.layerThicknessAsDouble > 0), "usable_selection_metadata");
                if (i === 0 || i === Math.floor(profiles.length / 2) || i === profiles.length - 1) {
                    const native = Settings.Registry.qml_findPrintSetting(entry.id);
                    verify(native && native.qml_supportsMachineTypeModel(machine), "native_compatibility_filter");
                    for (const field of fields) verify(native[field] === entry[field], "native_metadata_snapshot");
                }
            }
            phase = 2;
            const identifier = {machine_type_id: machineId, required_capabilities: capabilities,
                versioned_material_code: argument("--material"), layer_thickness_mm: Number(argument("--thickness"))};
            const defaults = resolver.resolve(identifier);
            verify(defaults && ids.has(String(defaults.id)), "native_recommended_default_is_available");
            const expected = profiles.find(value => String(value.id) === String(defaults.id));
            verify(expected.printSettingCode === defaults.printSettingCode
                && expected.layerThicknessAsString === defaults.layerThicknessAsString,
                "recommended_default_metadata");
            const sorted = resolver.sortedProfiles(identifier);
            verify(sorted.length > 0 && resolver.error === "", "native_sorted_profiles");
            const matching = profiles.filter(value => value.versionedMaterialCode === identifier.versioned_material_code
                && !value.isAdaptiveThickness && value.layerThicknessAsDouble === identifier.layer_thickness_mm);
            verify(sorted.length === matching.length
                && sorted.every(value => matching.some(candidate => String(candidate.id) === String(value.id))),
                "sorted_profiles_match_native_catalog");
            verify(String(sorted[0].id) === String(defaults.id), "native_order_preserves_recommended_default");
            const repeated = resolver.sortedProfiles(identifier);
            verify(JSON.stringify(repeated.map(value => String(value.id)))
                === JSON.stringify(sorted.map(value => String(value.id))), "stable_native_order");
            sorted[0].name = "Changed sorted snapshot";
            verify(repeated[0].name === defaults.name, "ordered_snapshot_owns_metadata");
            verify(resolver.sortedProfiles({}).length === 0 && resolver.error.length > 0,
                "reject_invalid_material_identifier");
            verify(resolver.sortedProfiles(identifier).length === sorted.length && resolver.error === "",
                "sorted_profiles_recover_after_invalid_identifier");
            const first = profiles[0];
            const native = Settings.Registry.qml_findPrintSetting(first.id);
            const original = native.name;
            first.name = "Changed returned snapshot";
            verify(native.name === original, "snapshot_does_not_mutate_registry");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === before, "catalog_preserves_active_selection");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
