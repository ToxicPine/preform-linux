import QtQuick
import QtQuick.Window
import Presets 1.0 as Presets
import LibPreForm.Native 1.0 as Native
import NativePresetSelectionFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Fixtures.PresetSelectionFixture fixture: Fixtures.PresetSelectionFixture {}
    property var model
    property var retained
    property var sources
    property var result
    property var replacement
    property var retiring
    property var ui
    property var events: []
    property var lastRequested
    property string phase: "initial"
    property var baseline
    property string firstId
    function verify(condition, code) { if (!condition) throw code; }
    function equal(a,b) { return JSON.stringify(a) === JSON.stringify(b); }
    function expect(names, code) { verify(equal(events,names),code); events = []; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_preset_selection",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,events,factoryError:factory.error}));
        Qt.exit(1);
    }
    function create(values, selected) {
        const instance = factory.presetSelection(values,selected);
        verify(instance && factory.error === "", "native_backed_selection_created");
        return instance;
    }
    function descendants(item, predicate) {
        let found = predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) found = found.concat(descendants(child,predicate));
        return found;
    }
    function button(text) {
        const labels = descendants(ui, item => item.text === text);
        verify(labels.length === 1, "original_action_label_present");
        let parent = labels[0].parent;
        while (parent && parent !== ui) {
            const area = parent.children.find(child => child.cursorShape !== undefined && typeof child.clicked === "function");
            if (area) return area;
            parent = parent.parent;
        }
        throw "original_action_mouse_area_present";
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            baseline = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            const empty = create([],null);
            verify(!empty.isPresetSelected && empty.presets.length === 0 && !empty.qml_isCardSelected(null),
                "empty_selection_defaults");
            sources = Presets.Registry.getDefaultPresets();
            firstId = sources[0].id;
            model = create([sources[0],sources[1],sources[0]],null);
            const args = Qt.application.arguments;
            verify(fixture.save(model,args[args.indexOf("--test-root") + 1] + "contract.json"), "original_contract_saved");
            const a = model.presets, b = model.presets;
            verify(a.length === 3 && a[0] !== sources[0] && a[0] !== b[0]
                && a[0].id === firstId && a[2].id === firstId && a[1].id === sources[1].id,
                "ordered_duplicate_values_publish_fresh_snapshot_wrappers");
            const profile = a[0].qml_getPrintSetting();
            const name = profile.name;
            profile.name = "Getter mutation λ";
            verify(model.presets[0].qml_getPrintSetting().name === name,
                "published_profile_mutation_does_not_modify_stored_preset");
            for (const signal of ["selectionChanged","cardClicked","addPresetRequested"])
                model[signal].connect(() => events.push(signal));
            model.editPresetRequested.connect(value => { events.push("editPresetRequested"); lastRequested = value; });
            model.deletePresetRequested.connect(value => { events.push("deletePresetRequested"); lastRequested = value; });
            phase = "value_identity";
            model.qml_selectCard(a[0]);
            expect(["selectionChanged","cardClicked"],"selection_notifies_before_click");
            verify(model.isPresetSelected && model.qml_isCardSelected(a[2]) && !model.qml_isCardSelected(a[1])
                && !model.qml_isCardSelected(null), "highlighting_uses_uuid_identity");
            model.qml_selectCard(model.presets[0]);
            expect(["cardClicked"],"copied_wrapper_of_same_value_is_a_click_without_selection_change");
            model.qml_selectCard(Presets.Registry.findDefaultPreset(firstId));
            expect(["cardClicked"],"registry_snapshot_retains_immutable_value_identity");
            const data = JSON.parse(JSON.stringify(sources[0].data));
            data.name = "Replacement with the same UUID";
            result = Presets.Registry.makeCustomPreset(data);
            verify(result && result.succeeded(),"replacement_value_created");
            replacement = result.value();
            verify(replacement.id === firstId && replacement.name !== sources[0].name,
                "same_uuid_new_immutable_value");
            model.qml_selectCard(replacement);
            expect(["selectionChanged","cardClicked"],"replacement_value_notifies_even_when_uuid_matches");
            verify(model.qml_isCardSelected(a[0]),"replacement_still_highlights_existing_uuid");
            model.qml_selectCard(replacement);
            expect(["cardClicked"],"repeated_replacement_value_is_silent_except_click");
            model.qml_selectCard(null);
            expect(["selectionChanged","cardClicked"],"null_card_clears_selection_and_clicks");
            model.qml_selectCard(null);
            expect(["cardClicked"],"repeated_null_card_still_clicks");
            model.qml_deselectCurrentPreset();
            expect([],"empty_deselect_is_silent");
            model.qml_selectCard(a[1]);
            expect(["selectionChanged","cardClicked"],"another_uuid_selects");
            model.qml_deselectCurrentPreset();
            expect(["selectionChanged"],"explicit_deselect_does_not_click");
            model.qml_editCard(replacement);
            expect(["editPresetRequested"],"edit_request_does_not_change_selection");
            verify(lastRequested === replacement,"edit_forwards_exact_typed_wrapper");
            model.qml_deleteCard(null);
            expect(["deletePresetRequested"],"null_delete_request_is_forwarded");
            verify(lastRequested === null,"delete_preserves_null");
            model.addPresetRequested();
            expect(["addPresetRequested"],"add_signal_is_callable_from_original_qml");
            verify(fixture.discard(model,a[0]),"const_method_supports_discarded_return");
            phase = "source_lifetime";
            retiring = Presets.Registry.findDefaultPreset(firstId);
            retained = create([retiring],retiring);
            verify(retained.isPresetSelected,"initial_selected_value_captured");
            retiring.destroy();
            afterRelease.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id: afterRelease
        interval: 100
        onTriggered: {
            try {
                verify(retained.isPresetSelected && retained.presets[0].id === firstId
                    && retained.qml_isCardSelected(Presets.Registry.findDefaultPreset(firstId)),
                    "source_wrapper_destruction_preserves_owned_selection_and_cards");
                phase = "original_selection_item";
                const component = Qt.createComponent("qrc:/qt/qml/UI/JobSetup/PresetSelectionItem.qml");
                verify(component.status === Component.Ready,"original_selection_item_component_ready");
                ui = component.createObject(check.contentItem,{width:check.width,presetSelectionModel:model});
                verify(ui,"original_selection_item_created");
                finish.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: finish
        interval: 300
        onTriggered: {
            try {
                const cards = descendants(ui,item => item.preset !== undefined && item.preset !== null && typeof item.clicked === "function");
                verify(cards.length === 3 && ui.implicitHeight > 0,"original_cards_render_with_duplicate_presets");
                cards[0].clicked();
                expect(["selectionChanged","cardClicked"],"original_card_selects_native_backed_value");
                verify(cards[0].selected && cards[2].selected && !cards[1].selected,
                    "original_cards_react_by_uuid_including_duplicates");
                cards[0].editRequested();
                expect(["editPresetRequested"],"original_card_edit_handler");
                verify(lastRequested.id === firstId,"original_card_edit_preserves_preset");
                cards[1].deleteRequested();
                expect(["deletePresetRequested"],"original_card_delete_handler");
                button("New Preset").clicked(null);
                expect(["addPresetRequested"],"original_new_preset_button");
                button("No Preset").clicked(null);
                expect(["selectionChanged"],"original_no_preset_button_deselects_without_click");
                verify(!model.isPresetSelected,"original_custom_material_mode_is_unselected");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "preset_selection_does_not_mutate_active_project");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
