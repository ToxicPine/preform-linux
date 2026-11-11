import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 1000
    visible: true
    color: "white"
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property var filters: ["Dental", "Engineering", "Casting", "Medical", "Powder", "General Purpose", "Form X", "Other"]
    property Job.SelectMaterialStep step
    property Job.BaseJobSetupStep baseStep: step
    property Job.MaterialSelectionModel oldModel
    property var resin
    property var dental
    property int changes: 0
    property int clicks: 0
    property int replacements: 0
    property int filterChanges: 0
    property int phase: 0
    property string activeId
    Columns.GridRoot {
        id: capture
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: section
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: check.step !== null
            readonly property Job.BaseJobSetupStep jobSetupStepModel: check.step
            source: check.step ? check.step.sectionComponentUrl : ""
        }
    }
    Connections {
        target: check.step
        function onSelectionChanged() { ++check.changes; }
        function onCardClicked() { ++check.clicks; }
        function onMaterialSelectionModelChanged() { ++check.replacements; }
        function onMaterialCategoryFiltersChanged() { ++check.filterChanges; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_step",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error, phase: phase,
            changes: changes, clicks: clicks, replacements: replacements,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function machine(id) {
        for (const value of Plugins.Manager.machineTypes) {
            const identity = resolver.machineIdentifier(value);
            if (identity.machine_type_id === id && identity.required_capabilities.length === 0) return value;
        }
        throw "native_machine_model_missing";
    }
    function descendants(item, predicate) {
        let found = predicate(item) ? [item] : [];
        for (const child of item.children || []) found = found.concat(descendants(child, predicate));
        return found;
    }
    function card(name) { return step.materialSelectionModel.listModels.find(value => value.title === name); }
    function view(model) {
        return descendants(section.item, item => item.cardModel === model && item.selected !== undefined
            && typeof item.clicked === "function")[0];
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            resin = machine("FORM-4-0");
            dental = machine("FRMB-3-0");
            step = factory.materialStep(resin, "FLGPBK05", false, filters, 2);
            verify(step && baseStep && factory.error === "", "typed_material_step_inheritance");
            verify(step.visible && !step.canBeHalfWidth && step.stepNumber === 2 && step.section === 1
                && step.shortTitle === "Material" && step.title === "Choose Material"
                && step.description === "Choose the material you would like to print with."
                && step.actionButtonComponentUrl.toString() === "", "upstream_material_step_metadata");
            verify(step.materialCategoryFilters.join(",") === filters.join(",")
                && factory.selectedMaterialCode(step) === "FLGPBK05", "initial_material_selection_and_filters");
            const original = step.materialSelectionModel;
            verify(!factory.configureMaterialStep(step, null, "", false, filters, 2)
                && factory.error === "ExpectedMachineTypeModel" && step.materialSelectionModel === original,
                "invalid_machine_preserves_material_step");
            verify(!factory.configureMaterialStep(step, resin, "", false, filters, -1)
                && factory.error === "InvalidJobSetupStepNumber" && step.materialSelectionModel === original,
                "invalid_step_number_preserves_material_step");
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 500
        onTriggered: {
            try {
                check.verify(section.status === Loader.Ready && section.item.selectMaterialStep === check.step,
                    "original_material_step_component_loads");
                if (check.phase === 0) {
                    const white = check.card("White");
                    const control = check.view(white);
                    check.verify(control && control.width > 0 && control.height > 0, "original_material_card_geometry");
                    control.clicked();
                    check.verify(control.selected && check.factory.selectedMaterialCode(check.step) === "FLGPWH05"
                        && check.changes === 1 && check.clicks === 1, "original_material_card_commits_native_identity");
                    control.clicked();
                    check.verify(check.changes === 1 && check.clicks === 2, "repeated_material_click_preserves_selection");
                    check.oldModel = check.step.materialSelectionModel;
                    check.oldModel.qml_forceRefresh();
                    check.verify(check.step.materialSelectionModel !== check.oldModel && check.replacements === 1
                        && check.changes === 1 && check.filterChanges === 0
                        && check.factory.selectedMaterialCode(check.step) === "FLGPWH05", "force_refresh_preserves_material_selection");
                    check.verify(check.oldModel.listModels.length > 0, "animation_retains_old_material_model");
                    check.oldModel.qml_selectMaterial(check.oldModel.listModels.find(card => card.title === "Black"));
                    check.verify(check.changes === 1 && check.clicks === 2
                        && check.factory.selectedMaterialCode(check.step) === "FLGPWH05", "retired_model_signals_disconnected");
                    check.phase = 1;
                    settle.start();
                } else if (check.phase === 1) {
                    check.verify(check.view(check.card("White")).selected, "replacement_grid_preserves_highlight");
                    check.verify(check.factory.configureMaterialStep(check.step, check.dental, "FLDBLP01", true, ["Dental", "General Purpose"], 3)
                        && check.factory.error === "", "dental_material_step_configuration");
                    check.verify(check.changes === 2 && check.replacements === 2 && check.filterChanges === 1
                        && check.step.stepNumber === 3 && check.factory.selectedMaterialCode(check.step) === "FLDBLP01",
                        "material_step_configuration_notifications");
                    check.phase = 2;
                    settle.start();
                } else {
                    const group = check.card("Denture Base");
                    const control = check.view(group);
                    check.verify(control && control.selected && group.learnMoreUrl.toString().startsWith("https://dental.formlabs.com/store/materials/"),
                        "original_group_card_uses_dental_catalog");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "material_step_preserves_active_scene");
                    const args = Qt.application.arguments;
                    const output = args.indexOf("--screenshot");
                    if (output >= 0) {
                        check.verify(output + 1 < args.length, "missing_screenshot_path");
                        check.verify(check.contentItem.grabToImage(result => {
                            try { check.verify(result.saveToFile(args[output + 1]), "screenshot_save"); Qt.exit(0); }
                            catch (error) { check.fail(error); }
                        }), "screenshot_capture");
                    } else Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
