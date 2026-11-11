import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_choices_adaptive",
            code: typeof error === "string" ? error : "qml_exception",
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
            verify(machine !== null, "native_legacy_machine");
            const candidates = resolver.availableProfiles(machine).filter(value => value.isAdaptiveThickness);
            verify(candidates.length > 0 && resolver.error === "", "native_adaptive_profile");
            const identifier = resolver.machineIdentifier(machine);
            identifier.versioned_material_code = candidates[0].versionedMaterialCode;
            identifier.layer_thickness_mm = "adaptive";
            const ordered = resolver.sortedProfiles(identifier);
            verify(ordered.length > 0 && resolver.error === ""
                && ordered.every(value => value.isAdaptiveThickness
                    && value.versionedMaterialCode === candidates[0].versionedMaterialCode),
                "native_adaptive_profile_order");
            const recommended = resolver.resolve(identifier);
            verify(recommended && String(recommended.id) === String(ordered[0].id),
                "adaptive_recommended_default");
            const model = factory.thicknesses(machine, candidates[0].versionedMaterialCode, "ADAPTIVE");
            verify(model && factory.error === "" && model.cardList.length > 0, "adaptive_selection_model");
            const card = model.cardList[model.cardList.length - 1];
            verify(card.title === "Adaptive" && card.description === "Varies layer thickness according to part geometry"
                && card.iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/thickness_adaptive.svg",
                "native_adaptive_card_presentation");
            verify(model.qml_isCardSelected(card), "adaptive_selection_retained");
            let selections = 0;
            let clicks = 0;
            model.selectionChanged.connect(() => ++selections);
            model.cardClicked.connect(() => ++clicks);
            model.qml_selectCard(card);
            verify(selections === 0 && clicks === 1, "adaptive_repeated_click");
            const numeric = model.cardList.find(value => value !== card);
            verify(numeric, "native_numeric_alternative");
            model.qml_selectCard(numeric);
            model.qml_selectCard(card);
            verify(selections === 2 && clicks === 3 && model.qml_isCardSelected(card), "adaptive_numeric_round_trip");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
