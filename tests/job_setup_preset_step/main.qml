import QtQuick
import QtQuick.Window
import Presets 1.0 as Presets
import LibPreForm.Native 1.0 as Native
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns
import NativePresetStepFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Fixtures.PresetStepFixture fixture: Fixtures.PresetStepFixture {}
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    property Job.SelectPresetStep step
    property Job.BaseJobSetupStep baseStep: step
    property var section
    property var model
    property var previous
    property var first
    property var second
    property var replacement
    property var results: []
    property var events: []
    property var lastRequested
    property var transientRegistry
    property var transientFactory
    property var retiringStep
    property var retainedModel
    property var baseline
    property string phase: "initial"
    Columns.GridRoot {
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: view
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: false
            readonly property Job.BaseJobSetupStep jobSetupStepModel: check.step
            source: check.step ? check.step.sectionComponentUrl : ""
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function expect(names, code) { verify(JSON.stringify(events) === JSON.stringify(names),code); events = []; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_preset_step",phase,
            code:typeof error === "string" ? error : "qml_exception",events,
            line:typeof error === "string" ? 0 : error.lineNumber || 0,factoryCode:factory.error}));
        Qt.exit(1);
    }
    function descendants(item, predicate) {
        let result = predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) result = result.concat(descendants(child,predicate));
        return result;
    }
    function make(data, save) {
        const result = save ? Presets.Registry.saveCustomPreset(data) : Presets.Registry.makeCustomPreset(data);
        results.push(result);
        verify(result && result.succeeded(),"real_preset_document_resolved");
        return result.value();
    }
    function configure(source, value) {
        verify(factory.configurePresetStep(step,source,value) && factory.error === "", "step_configured");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            baseline = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            const defaults = Presets.Registry.getDefaultPresets();
            first = make(Object.assign({},defaults[0].data,{id:"12345678-1234-1234-1234-123456789001",name:"Custom α"}),true);
            second = make(Object.assign({},defaults[1].data,{id:"12345678-1234-1234-1234-123456789002",name:"Custom β"}),true);
            replacement = make(Object.assign({},first.data,{name:"Replacement with same UUID"}),false);
            step = factory.presetStep(null,null,2);
            verify(step && baseStep && step.presetSelectionModel === null && factory.error === "", "empty_typed_step");
            verify(baseStep.visible && !baseStep.canBeHalfWidth && baseStep.stepNumber === 2
                && baseStep.shortTitle === "Preset" && baseStep.title === "Choose Preset"
                && baseStep.description === "Choose a preset for a specific indication, or set up a different job without a preset."
                && baseStep.linkText === "" && baseStep.linkTooltipText === "" && baseStep.learnMoreLinkUrl === ""
                && baseStep.notifications.length === 0 && baseStep.section === 0
                && baseStep.actionButtonComponentUrl.toString() === "", "original_step_defaults");
            const args = Qt.application.arguments;
            verify(fixture.save(step,args[args.indexOf("--test-root") + 1] + "contract.json"),"original_contract_saved");
            section = factory.section("Presets",[step]);
            verify(section.summaryText === "" && factory.presetStepSelection(step) === null,"empty_summary_and_selection");
            for (const signal of ["presetSelectionModelChanged","selectionChanged","isPresetSelectedChanged","cardClicked","addPresetRequested"])
                step[signal].connect(() => events.push(signal));
            step.editPresetRequested.connect(value => { events.push("editPresetRequested"); lastRequested = value; });
            step.deletePresetRequested.connect(value => { events.push("deletePresetRequested"); lastRequested = value; });
            configure(Presets.Registry,null);
            expect(["presetSelectionModelChanged"],"registry_change_only_replaces_model");
            model = step.presetSelectionModel;
            previous = step.presetSelectionModel;
            verify(model !== previous && model.presets.length === 2
                && model.presets.every(value => value.id === first.id || value.id === second.id),
                "each_read_is_a_fresh_custom_only_model");
            configure(Presets.Registry,null);
            expect([],"same_registry_and_selection_are_silent");
            phase = "selection";
            model.qml_selectCard(first);
            expect(["presetSelectionModelChanged","selectionChanged","isPresetSelectedChanged","cardClicked"],"selection_signal_order");
            verify(section.summaryText === first.name && factory.presetStepSelection(step).id === first.id,
                "selected_value_updates_section_summary");
            verify(!previous.isPresetSelected && model.isPresetSelected,"previous_models_keep_independent_selection");
            model.qml_selectCard(replacement);
            expect(["cardClicked"],"step_compares_uuid_while_model_compares_value");
            verify(section.summaryText === first.name && factory.presetStepSelection(step).name === first.name,
                "same_uuid_preserves_original_immutable_value");
            const fresh = step.presetSelectionModel;
            verify(fresh.isPresetSelected && fresh.qml_isCardSelected(first),"fresh_model_captures_current_selection");
            model.qml_selectCard(second);
            expect(["presetSelectionModelChanged","selectionChanged","cardClicked"],"another_uuid_keeps_selected_status");
            previous.qml_selectCard(first);
            expect(["presetSelectionModelChanged","selectionChanged","cardClicked"],"outgoing_model_can_still_update_step");
            previous.qml_deselectCurrentPreset();
            expect(["presetSelectionModelChanged","selectionChanged","isPresetSelectedChanged"],"deselect_order_without_click");
            verify(section.summaryText === "" && factory.presetStepSelection(step) === null,"deselect_clears_summary");
            fresh.qml_editCard(replacement);
            expect(["editPresetRequested"],"typed_edit_signal_forwarded");
            verify(lastRequested === replacement,"exact_edit_wrapper_preserved");
            fresh.qml_deleteCard(null);
            expect(["deletePresetRequested"],"null_delete_signal_forwarded");
            verify(lastRequested === null,"null_delete_preserved");
            fresh.addPresetRequested();
            expect(["addPresetRequested"],"add_signal_forwarded");
            configure(null,second);
            expect(["presetSelectionModelChanged","presetSelectionModelChanged","selectionChanged","isPresetSelectedChanged"],
                "registry_and_selection_changes_are_separate");
            verify(step.presetSelectionModel === null && section.summaryText === second.name,
                "missing_registry_preserves_selection");
            verify(!factory.configurePresetStep(step,check,second) && factory.error === "ExpectedPresetRegistry"
                && step.presetSelectionModel === null && section.summaryText === second.name,"invalid_registry_rejected");
            verify(!factory.configurePresetStep(step,Presets.Registry,check) && factory.error === "ExpectedPreset"
                && step.presetSelectionModel === null && section.summaryText === second.name,"invalid_selection_does_not_replace_registry");
            configure(Presets.Registry,second);
            expect(["presetSelectionModelChanged"],"restore_registry_without_selection_change");
            phase = "original_step_view";
            view.active = true;
            render.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id: render
        interval: 500
        onTriggered: {
            try {
                verify(view.status === Loader.Ready && view.item && view.item.implicitHeight > 0,"original_step_renders");
                const cards = descendants(view.item,item => item.preset !== undefined && item.preset && typeof item.clicked === "function");
                verify(cards.length === 2,"original_step_shows_custom_presets");
                const card = cards.find(item => item.preset.id === first.id);
                card.clicked();
                expect(["presetSelectionModelChanged","selectionChanged","cardClicked"],"original_card_updates_step");
                transition.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: transition
        interval: 600
        onTriggered: {
            try {
                const cards = descendants(view.item,item => item.preset !== undefined && item.preset && typeof item.clicked === "function");
                verify(cards.length === 2 && cards.find(item => item.preset.id === first.id).selected,
                    "original_animated_replacement_reflects_selection");
                view.active = false;
                transientRegistry = fixture.registry(Presets.Registry);
                configure(transientRegistry,first);
                expect(["presetSelectionModelChanged"],"new_registry_identity_replaces_model");
                retainedModel = step.presetSelectionModel;
                verify(transientRegistry.liveSnapshots() === 0,"internal_catalog_wrappers_released_after_snapshot");
                fixture.retire(transientRegistry);
                phase = "registry_lifetime";
                expired.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: expired
        interval: 100
        onTriggered: {
            try {
                expect([],"weak_registry_expiry_does_not_notify");
                verify(step.presetSelectionModel === null && section.summaryText === first.name,"weak_registry_expiry_is_safe");
                retainedModel.qml_selectCard(second);
                expect(["presetSelectionModelChanged","selectionChanged","cardClicked"],"retained_model_survives_registry");
                transientFactory = factoryComponent.createObject(check);
                retiringStep = transientFactory.presetStep(Presets.Registry,first,0);
                retainedModel = retiringStep.presetSelectionModel;
                transientFactory.destroy();
                phase = "step_lifetime";
                released.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: released
        interval: 100
        onTriggered: {
            try {
                retainedModel.qml_selectCard(second);
                retainedModel.qml_editCard(first);
                retainedModel.addPresetRequested();
                verify(retainedModel.isPresetSelected && retainedModel.qml_isCardSelected(second),"exposed_model_survives_step_without_stale_callbacks");
                expect([],"retired_step_is_disconnected");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "preset_step_does_not_mutate_active_project");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
