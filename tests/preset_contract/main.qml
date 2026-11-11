import QtQuick
import QtQuick.Window
import Presets 1.0 as Presets
import LibPreForm.Native 1.0 as Native
import NativePresetContractFixture 1.0 as Fixtures

Window {
    id: check
    width: 600
    height: 500
    visible: true
    readonly property Fixtures.PresetContractFixture fixture: Fixtures.PresetContractFixture {}
    property string phase: "initial"
    property var card
    property var baseline
    property var presets
    property var result
    function path(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf("--test-root") + 1] + name;
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"preset_contract",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            baseline = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            const registry = Presets.Registry;
            presets = registry.getDefaultPresets();
            verify(presets.length === 26 && presets.every(value => value.name.length > 0),
                "typed_preset_list_is_available_to_qml");
            verify(fixture.sequence(registry,"getDefaultPresets",26)
                && fixture.sequence(registry,"getCustomPresets",0),
                "genuine_preset_pointer_sequence_and_copy_on_write");
            const preset = presets[0];
            result = registry.makeCustomPreset(preset.data);
            verify(result && result.succeeded() && result.value() && result.error() === "",
                "typed_preset_creation_result");
            for (const entry of [[registry,"registry"],[preset,"preset"],[result,"result"]])
                verify(fixture.save(entry[0],path(entry[1] + ".json")), "original_contract_saved");
            registry.setWorkingPreset(preset);
            const retained = registry.getWorkingPreset();
            verify(retained && retained !== preset && retained.id === preset.id,
                "typed_working_preset_is_an_independent_snapshot");
            verify(fixture.discard(registry,preset,result), "typed_methods_support_discarded_returns");
            phase = "original_card";
            const component = Qt.createComponent("qrc:/qt/qml/UI/JobSetup/PresetsListCardView.qml");
            verify(component.status === Component.Ready, "original_preset_card_component_ready");
            card = component.createObject(check.contentItem, {
                preset,implicitWidth:340,implicitHeight:240,selected:true
            });
            verify(card && card.preset === preset && card.selected, "original_card_accepts_typed_preset");
            finish.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id: finish
        interval: 300
        onTriggered: {
            try {
                verify(card.effectiveWidth > 0 && card.effectiveHeight > 0,
                    "original_card_lays_out_and_renders");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "preset_interface_calls_leave_active_project_unchanged");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
