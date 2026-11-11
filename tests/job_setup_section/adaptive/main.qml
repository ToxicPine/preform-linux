import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_section_adaptive",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            let machine = null;
            for (const value of Plugins.Manager.machineTypes) {
                const metadata = Plugins.Manager.qml_getMachineTypeMetadata(value);
                const id = resolver.machineIdentifier(value);
                if (metadata.longPrettyMachineType.startsWith("Form 3") && id.required_capabilities.length === 0)
                    machine = value;
            }
            verify(machine, "native_adaptive_machine");
            const profiles = resolver.availableProfiles(machine).filter(value => value.isAdaptiveThickness);
            verify(profiles.length > 0 && resolver.error === "", "native_adaptive_profile");
            const step = factory.thickness(machine, profiles[0].versionedMaterialCode, "ADAPTIVE", 1);
            verify(step && factory.error === "", "native_adaptive_step");
            const section = factory.section("Global Settings", [step]);
            verify(section && section.summaryText === "Adaptive Layer Thickness", "original_adaptive_summary");
            let changes = 0;
            section.selectionsChanged.connect(() => ++changes);
            const model = step.layerThicknessSelectionModel;
            const adaptive = model.cardList.find(card => card.title === "Adaptive");
            const numeric = model.cardList.find(card => card !== adaptive);
            verify(adaptive && numeric && model.qml_isCardSelected(adaptive), "native_adaptive_choices");
            const decimalPoint = Qt.application.arguments[Qt.application.arguments.indexOf("--decimal-point") + 1];
            verify(numeric.title.includes(decimalPoint), "native_numeric_locale");
            model.qml_selectCard(numeric);
            verify(changes === 1 && section.summaryText === numeric.title + " Layer Thickness",
                "localized_numeric_summary");
            model.qml_selectCard(adaptive);
            verify(changes === 2 && section.summaryText === "Adaptive Layer Thickness", "adaptive_summary_restored");
            model.qml_selectCard(adaptive);
            verify(changes === 2, "repeat_adaptive_selection_is_silent");
            verify(factory.configureThickness(step, machine, "missing", null, 1)
                && changes === 3 && section.summaryText === "", "empty_choice_summary_cleared");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
