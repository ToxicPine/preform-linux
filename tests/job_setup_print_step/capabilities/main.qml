import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

QtObject {
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string machineId: ""
    function verify(condition, code) { if (!condition) throw code; }
    function checkStep(machine, capabilities, material, thickness) {
        const identifier = resolver.machineIdentifier(machine);
        identifier.versioned_material_code = material;
        identifier.layer_thickness_mm = thickness;
        const config = Object.assign({}, capabilities, {minimize_seamline: true,
            job_label_enabled: false, bp2_optimized: false, timelapse_enabled: false,
            show_descriptions: true, download_url: ""});
        const step = factory.printSettings(identifier, null, config, 4);
        verify(step && factory.error === "", "native_policy_step_creation");
        verify(step.seamlineSettingSupported === capabilities.seamline_supported
            && step.jobLabelSupported === capabilities.job_label_supported
            && step.bp2OptimizationSupported === capabilities.bp2_supported
            && step.timelapseSupported === capabilities.timelapse_supported,
            "native_policy_step_properties");
        verify(step.printSettingSelectionModel.cardList.length > 0, "native_policy_profile_cards");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const checked = new Set();
            // Expectations are the desktop's printer-type policies, independently
            // recovered from its getters and the pinned SDK implementation.
            const expected = {
                "CLQU-1-0": [false, false, false, false],
                "DGJR-1-0": [false, false, true, false],
                "FORM-4-0": [false, false, false, true],
                "FRML-4-0": [false, false, false, true],
                "FORM-3-1": [false, false, true, false],
                "FORM-3-2": [false, false, true, false],
                "FRMB-3-0": [false, false, true, false],
                "FRMB-3-1": [false, false, true, false],
                "DGSR-1-0": [false, true, false, false],
                "FRBL-3-0": [false, true, false, false],
                "FORM-2-0": [false, false, false, false],
                "CELL-0-0": [false, false, false, false],
                "CLRK-1-2": [false, false, false, false],
                "PILK-1-0": [true, false, false, false],
                "FS30-1-0": [true, false, false, false],
                "FUSX-1-0": [true, false, false, false],
                "FUSL-2-0": [true, false, false, false],
                "SIFT-1-0": [false, false, false, false],
                "SIFT-1-1": [false, false, false, false],
                "CURL-1-0": [false, false, false, false],
                "CURL-1-1": [false, false, false, false],
                "CHEW-1-0": [false, false, false, false],
                "WSHL-1-0": [false, false, false, false]
            };
            const keys = ["job_label_supported", "seamline_supported", "bp2_supported", "timelapse_supported"];
            for (const machine of Plugins.Manager.machineTypes) {
                const identifier = resolver.machineIdentifier(machine);
                machineId = identifier.machine_type_id;
                const policy = expected[machineId];
                if (!policy) continue;
                const capabilities = factory.printerCapabilities(machine);
                verify(factory.error === "" && Object.keys(capabilities).length === 4, "native_policy_shape");
                for (let index = 0; index < keys.length; ++index)
                    verify(typeof capabilities[keys[index]] === "boolean"
                        && capabilities[keys[index]] === policy[index], "native_policy_" + keys[index]);
                checked.add(machineId);
                if (machineId === "FORM-4-0" && identifier.required_capabilities.length === 0)
                    checkStep(machine, capabilities, "FLGPBK05", 0.1);
                if (machineId === "FS30-1-0") checkStep(machine, capabilities, "FLP12W01", 0.11);
            }
            verify(checked.size === Object.keys(expected).length, "native_policy_machine_coverage");
            for (const invalid of [null, "FORM-4-0", {}, {machine_type_id: "FORM-4-0"}]) {
                verify(Object.keys(factory.printerCapabilities(invalid)).length === 0
                    && factory.error === "ExpectedNativePrinterTypeModel", "invalid_machine_rejected");
            }
            const machine = Plugins.Manager.machineTypes[0];
            verify(Object.keys(factory.printerCapabilities(machine)).length === 4
                && factory.error === "", "native_policy_error_recovery");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_step_capabilities",
                code: typeof error === "string" ? error : "qml_exception",
                machine: machineId, factoryCode: factory.error}));
            Qt.exit(1);
        }
    })
}
