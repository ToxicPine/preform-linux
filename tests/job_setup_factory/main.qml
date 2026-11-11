import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    property int errors: 0
    readonly property Connections notifications: Connections {
        target: check.factory
        function onErrorChanged() { ++check.errors; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_factory",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const choices = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const machine = choices.find(type => type.name === 0).machineType;
            verify(Object.keys(factory.printerCapabilities(null)).length === 0
                && factory.error === "ExpectedNativePrinterTypeModel", "map_failure_returns_empty_map");
            const before = errors;
            factory.printerCapabilities(null);
            verify(errors === before, "repeated_error_is_silent");
            verify(Object.keys(factory.printerCapabilities(machine)).length > 0 && factory.error === "",
                "map_success_recovers_error_state");
            verify(factory.materialVersion(null) === null && factory.error === "ExpectedNativePrintSetting",
                "object_failure_returns_null");
            const profile = factory.defaultMaterialProfile(machine);
            verify(profile && factory.error === "" && factory.materialVersion(profile).versionString.length > 0,
                "object_success_after_error");
            verify(factory.materialSources(null).length === 0 && factory.error === "ExpectedMachineTypeModel",
                "list_failure_returns_empty_list");
            verify(factory.materialSources(machine).length > 0 && factory.error === "", "list_success_after_error");
            verify(factory.selectedMaterialCode(null) === "" && factory.error === "ExpectedMaterialCard",
                "string_failure_returns_empty_string");
            const material = factory.materialStep(machine, profile.versionedMaterialCode, false, [], 0);
            verify(material && factory.selectedMaterialCode(material) === profile.versionedMaterialCode && factory.error === "",
                "string_success_after_error");
            verify(factory.selectedThickness(null) == null && factory.error === "ExpectedLayerThicknessStep",
                "variant_failure_returns_invalid_value");
            const step = factory.thickness(machine, "FLGPBK05", 0.1, 0);
            verify(step && factory.selectedThickness(step) === 0.1 && factory.error === "", "variant_success_after_error");
            verify(!factory.configureThickness(null, machine, "FLGPBK05", 0.1, 1)
                && factory.error === "ExpectedLayerThicknessStep", "boolean_failure_returns_false");
            verify(factory.configureThickness(step, machine, "FLGPBK05", 0.1, 2)
                && factory.error === "" && step.stepNumber === 2, "boolean_success_after_error");
            factory.setVisible(null, false);
            verify(factory.error === "ExpectedJobSetupStep", "void_failure_sets_error");
            factory.setVisible(step, false);
            verify(!step.visible && factory.error === "", "void_success_after_error");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
