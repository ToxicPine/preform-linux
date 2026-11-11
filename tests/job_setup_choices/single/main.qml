import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    property Job.LayerThicknessSelectionModel model
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_choices_single",
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            let machine = null;
            for (const value of Plugins.Manager.machineTypes) {
                const id = resolver.machineIdentifier(value);
                if (id.machine_type_id === "FS30-1-0" && id.required_capabilities.length === 0) machine = value;
            }
            verify(machine !== null, "native_fuse_machine");
            const profiles = resolver.availableProfiles(machine).filter(value => value.versionedMaterialCode === "FLP12W01");
            verify(profiles.length > 0 && profiles.every(value => !value.isAdaptiveThickness
                && value.layerThicknessAsDouble === 0.11), "native_single_thickness");
            model = factory.thicknesses(machine, "FLP12W01", "ADAPTIVE");
            verify(model && factory.error === "" && model.cardList.length === 1, "single_thickness_model");
            const card = model.cardList[0];
            verify(card.title === "0.110\u00a0mm" && card.description === ""
                && card.iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/thickness_100.svg", "single_card_presentation");
            verify(model.qml_isCardSelected(card), "unsupported_adaptive_repairs_to_single_numeric");
            let selections = 0;
            let clicks = 0;
            model.selectionChanged.connect(() => ++selections);
            model.cardClicked.connect(() => ++clicks);
            model.qml_selectCard(card);
            verify(selections === 0 && clicks === 1 && model.qml_isCardSelected(card), "single_selection_click");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
