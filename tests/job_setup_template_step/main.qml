import QtQuick
import QtQuick.Window
import Presets 1.0 as Presets
import PreFormPluginManager 1.0 as Plugins
import LibPreForm.Native 1.0 as Native
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models
import UI.ColumnGrid 1.0 as Columns
import NativeTemplateStepFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Fixtures.TemplateStepFixture fixture: Fixtures.TemplateStepFixture {}
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property Models.FilteredPrintersListModel source: Models.FilteredPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        allowOnlyConnectedPrinters: false
        disableVirtualPrinters: false
    }
    property Job.SelectTemplateStep step
    property Job.BaseJobSetupStep baseStep: step
    property var list
    property var model
    property var retained
    property var templates
    property var section
    property var replacement
    property var result
    property var first
    property var large
    property var events: []
    property string lastPrinter
    property var lastRequested
    property string expectedPrinter
    property var registryProxy
    property var transientFactory
    property var retiringStep
    property var retainedList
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
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_template_step",phase,
            code:typeof error === "string" ? error : "qml_exception",events,factoryCode:factory.error,lastPrinter,expectedPrinter,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function descendants(item, predicate) {
        let found = predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) found = found.concat(descendants(child,predicate));
        return found;
    }
    function configure(registry, value) {
        verify(factory.configureTemplateStep(step,registry,value) && factory.error === "", "template_step_configured");
    }
    function filter(machine) {
        verify(factory.templateStepFilter(step,machine) && factory.error === "", "native_template_filter_selected");
    }
    function selected() { return factory.templateStepSelection(step); }
    function row(index) { return list.getRow(index); }
    function ids(values) { return values.map(value=>value.id).join(","); }
    function family(id) { return templates.filter(value=>value.machineType === id); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            baseline = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            templates = Presets.Registry.getDefaultPresets();
            step = factory.templateStep(null,null,4);
            verify(step && baseStep && factory.error === "" && step.templateSelectionModel === null,"empty_typed_step");
            verify(baseStep.visible && !baseStep.canBeHalfWidth && baseStep.stepNumber === 4
                && baseStep.shortTitle === "Template" && baseStep.title === "Choose a Template"
                && baseStep.description === "Templates contain job settings suggestions based on industry best-practices, but you can override them."
                && baseStep.linkText === "" && baseStep.linkTooltipText === "" && baseStep.learnMoreLinkUrl === ""
                && baseStep.notifications.length === 0 && baseStep.section === 0
                && baseStep.actionButtonComponentUrl.toString() === "", "original_template_defaults");
            list = step.filterablePrinterTypes;
            verify(list && list === step.filterablePrinterTypes && list.getRow(0).name === "Form 4B", "constant_fixed_dental_printer_list");
            verify(resolver.machineIdentifier(step.printerTypeFilter).machine_type_id === "FORM-4-0"
                && resolver.machineIdentifier(step.printerTypeFilter).required_capabilities.length === 0
                && !fixture.same(step.printerTypeFilter,row(0).machineType),"initial_plain_id_preserves_capability_distinction");
            const args = Qt.application.arguments;
            verify(fixture.save(step,args[args.indexOf("--test-root") + 1] + "contract.json"),"original_contract_saved");
            section = factory.section("Templates",[step]);
            verify(section && section.summaryText === "" && selected() === null,"default_selection_is_empty");
            for (const signal of ["templateSelectionModelChanged","selectionChanged","selectedTemplateChanged","printerTypeFilterChanged","cardClicked"])
                step[signal].connect(()=>events.push(signal));
            step.newPrinterRequested.connect(value=>{events.push("newPrinterRequested");lastRequested=value;lastPrinter=value ? value.printerId : "";});
            configure(Presets.Registry,null);
            expect(["templateSelectionModelChanged"],"registry_does_not_choose_a_template");
            model = step.templateSelectionModel;
            retained = step.templateSelectionModel;
            first = model.presets[0];
            verify(model !== retained && !model.isPresetSelected && model.presets.length >= 2
                && ids(model.presets) === ids(family("FORM-4-0")),"fresh_models_filter_defaults_in_original_order");
            configure(Presets.Registry,null);
            expect([],"unchanged_registry_and_empty_selection_are_silent");
            phase = "selection";
            model.qml_selectCard(first);
            expect(["printerTypeFilterChanged","templateSelectionModelChanged","selectionChanged","cardClicked"],
                "selection_driven_filter_notifies_before_model_change");
            verify(fixture.same(step.printerTypeFilter,row(0).machineType) && selected().id === first.id
                && section.summaryText === first.name && !retained.isPresetSelected,"selection_updates_summary_and_decorated_filter");
            model.qml_selectCard(model.presets[0]);
            expect(["cardClicked"],"same_immutable_value_is_only_a_click");
            result = Presets.Registry.makeCustomPreset(Object.assign({},first.data,{name:"Same UUID replacement"}));
            verify(result && result.succeeded(),"same_uuid_value_created");
            replacement = result.value();
            model.qml_selectCard(replacement);
            expect(["cardClicked"],"step_retains_same_uuid_value");
            verify(selected().name === first.name && section.summaryText === first.name,"same_uuid_preserves_summary");
            model.qml_selectCard(model.presets[1]);
            expect(["templateSelectionModelChanged","selectionChanged","cardClicked"],"same_family_template_does_not_change_filter");
            phase = "filter";
            filter(row(1).machineType);
            expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],
                "explicit_filter_chooses_first_before_filter_notification");
            large = step.templateSelectionModel;
            verify(large.presets.length > 0 && ids(large.presets) === ids(family("FRML-4-0"))
                && large.qml_isCardSelected(large.presets[0]) && selected().id === large.presets[0].id,
                "printer_filter_selects_first_matching_template");
            verify(list.selectedPrinterTypeName === 6 && list.getSelectionIndex() === -1,"template_filter_does_not_mutate_list_selection");
            filter(row(2).machineType);
            expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],"select_form3b_template_family");
            const legacy = step.templateSelectionModel;
            const legacyIds = ids(templates.filter(value=>["FRMB-3-0","FRMB-3-1"].includes(value.machineType)));
            verify(legacy.presets.length > 0 && ids(legacy.presets) === legacyIds,"family_filter_keeps_form3b_and_form3b_plus_templates");
            const plus = Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(["FRMB-3-1"])[0];
            verify(plus,"native_form3b_plus_model");
            filter(plus);
            expect(["printerTypeFilterChanged"],"same_selected_template_preserves_requested_family_variant");
            verify(fixture.same(step.printerTypeFilter,plus) && ids(step.templateSelectionModel.presets) === legacyIds,
                "native_family_normalization_includes_form3b_plus");
            filter(row(1).machineType);
            expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],"restore_form4bl_family");
            source.allowedMachineTypes = [row(1).machineType];
            const virtual = source.printers.find(printer=>printer.isVirtual);
            verify(virtual,"native_virtual_printer_for_request");
            step.qml_requestNewPrinterWithMachineType(virtual,row(1).machineType);
            expect(["newPrinterRequested"],"unchanged_filter_still_requests_printer");
            verify(lastRequested === virtual,"request_preserves_exact_printer_object");
            step.qml_requestNewPrinterWithMachineType(null,row(1).machineType);
            expect(["newPrinterRequested"],"null_printer_request_is_forwarded");
            verify(lastRequested === null,"request_preserves_null_printer");
            verify(!factory.templateStepFilter(step,"invalid") && factory.error === "ExpectedMachineTypeModel",
                "invalid_filter_rejected_without_change");
            expect([],"invalid_filter_has_no_notifications");
            const fuse = Plugins.Manager.machineTypes.find(value=>resolver.machineIdentifier(value).machine_type_id === "FS30-1-0");
            verify(fuse,"unavailable_template_family_is_native");
            filter(fuse);
            expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],"empty_family_clears_selection_safely");
            verify(fixture.same(step.printerTypeFilter,fuse) && step.templateSelectionModel.presets.length === 0
                && selected() === null && section.summaryText === "", "empty_family_keeps_filter_without_default_bounce");
            filter(row(1).machineType);
            expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],"restore_family_after_empty_choices");
            phase = "original_view";
            view.active = true;
            rendered.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id: rendered
        interval: 600
        onTriggered: {
            try {
                verify(view.status === Loader.Ready && view.item && view.item.implicitHeight > 0,"original_template_step_renders");
                const cards = descendants(view.item,item=>item.preset !== undefined && item.preset && typeof item.clicked === "function");
                verify(cards.length === family("FRML-4-0").length && cards.length > 1,"original_template_cards_match_filtered_family");
                cards[1].clicked();
                expect(["templateSelectionModelChanged","selectionChanged","cardClicked"],"original_template_card_selection");
                replaced.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: replaced
        interval: 600
        onTriggered: {
            try {
                const cards = descendants(view.item,item=>item.preset !== undefined && item.preset && typeof item.clicked === "function");
                verify(cards.length === family("FRML-4-0").length && cards[1].selected,"animated_view_preserves_selection");
                const buttons = descendants(view.item,item=>item.text === "Form 4B" && typeof item.clicked === "function");
                verify(buttons.length === 1,"original_printer_filter_button");
                source.allowedMachineTypes = [row(0).machineType];
                const virtual = source.printers.find(printer=>printer.isVirtual);
                verify(virtual,"real_virtual_printer_available");
                expectedPrinter = String(virtual.printerId);
                buttons[0].clicked();
                expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged","newPrinterRequested"],
                    "original_filter_resolves_virtual_printer_and_requests_it");
                verify(lastRequested === virtual,"original_filter_requests_exact_virtual_printer_object");
                verify(fixture.same(step.printerTypeFilter,row(0).machineType),"original_filter_updates_native_machine_model");
                view.active = false;
                phase = "registry_lifetime";
                registryProxy = fixture.registry(Presets.Registry,false);
                configure(registryProxy,selected());
                expect(["templateSelectionModelChanged"],"registry_replacement_does_not_select");
                retained = step.templateSelectionModel;
                verify(registryProxy.liveSnapshots() === 0,"temporary_native_catalog_wrappers_released");
                fixture.retire(registryProxy);
                expired.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id: expired
        interval: 100
        onTriggered: {
            try {
                expect([],"weak_registry_expiry_is_silent");
                verify(step.templateSelectionModel === null && selected(),"registry_expiry_preserves_selection");
                retained.qml_selectCard(retained.presets[1]);
                expect(["templateSelectionModelChanged","selectionChanged","cardClicked"],"outgoing_model_survives_registry");
                filter(row(1).machineType);
                expect(["printerTypeFilterChanged"],"filter_without_registry_is_safe");
                registryProxy = fixture.registry(Presets.Registry,true);
                configure(registryProxy,selected());
                expect(["templateSelectionModelChanged"],"empty_registry_replaces_only_model");
                filter(row(0).machineType);
                expect(["templateSelectionModelChanged","selectionChanged","printerTypeFilterChanged"],"empty_registry_clears_selection_without_crash");
                verify(step.templateSelectionModel.presets.length === 0 && selected() === null,"empty_registry_has_empty_model");
                transientFactory = factoryComponent.createObject(check);
                retiringStep = transientFactory.templateStep(Presets.Registry,first,0);
                retained = retiringStep.templateSelectionModel;
                retainedList = retiringStep.filterablePrinterTypes;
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
                retained.qml_selectCard(retained.presets[1]);
                verify(retained.isPresetSelected && retainedList.getRow(0).name === "Form 4B", "models_survive_step_destruction");
                expect([],"retired_step_has_no_callbacks");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "template_actions_do_not_mutate_active_project");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
