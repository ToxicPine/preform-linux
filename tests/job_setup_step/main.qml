import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 700
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    property Job.LayerThicknessStep step
    property Job.BaseJobSetupStep baseStep: step
    property Job.LayerThicknessSelectionModel oldModel
    property Job.LayerThicknessStep ownedStep
    property Job.LayerThicknessSelectionModel ownedModel
    property var resin
    property var powder
    property int changes: 0
    property int clicks: 0
    property int replacements: 0
    property int visibilityChanges: 0
    property int links: 0
    property int phase: 0
    property string activeId
    Columns.GridRoot {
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
        function onLayerThicknessSelectionModelChanged() { ++check.replacements; }
        function onIsVisibleChanged() { ++check.visibilityChanges; }
        function onLinkActionTriggered() { ++check.links; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_step",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, changes: changes, clicks: clicks, replacements: replacements,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function visibleTexts(item, result) {
        if (item.visible && item.opacity > 0 && typeof item.text === "string") result.push(item.text);
        for (const child of item.children) visibleTexts(child, result);
    }
    function hasCard(item, card) {
        if (item.cardModel === card) return true;
        for (const child of item.children) if (hasCard(child, card)) return true;
        return false;
    }
    function visual(item, card) {
        if (typeof item.clicked === "function" && typeof item.selected === "boolean" && hasCard(item, card)) return item;
        for (const child of item.children) {
            const result = visual(child, card);
            if (result) return result;
        }
        return null;
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            for (const machine of Plugins.Manager.machineTypes) {
                const id = resolver.machineIdentifier(machine);
                if (id.required_capabilities.length !== 0) continue;
                if (id.machine_type_id === "FORM-4-0") resin = machine;
                if (id.machine_type_id === "FS30-1-0") powder = machine;
            }
            verify(resin && powder, "native_machine_models");
            step = factory.thickness(resin, "FLGPBK05", 0.1, 3);
            verify(step && baseStep && factory.error === "", "typed_step_inheritance");
            verify(baseStep.visible && baseStep.canBeHalfWidth && baseStep.stepNumber === 3
                && baseStep.shortTitle === "Layer Thickness" && baseStep.title === "Choose Layer Thickness",
                "upstream_step_identity");
            verify(baseStep.description === "Layer thickness affects both the speed and the Z-axis resolution of a print."
                && baseStep.learnMoreLinkUrl === "https://support.formlabs.com/s/article/Adjusting-layer-thickness"
                && baseStep.linkText === "" && baseStep.linkTooltipText === ""
                && baseStep.notifications.length === 0 && baseStep.section === 1
                && baseStep.actionButtonComponentUrl.toString() === "", "upstream_step_fields");
            verify(factory.selectedThickness(step) === 0.1 && step.layerThicknessSelectionModel.cardList.length === 3,
                "native_initial_selection");
            let readonly = false;
            try { baseStep.stepNumber = 99; } catch (_) { readonly = true; }
            verify(readonly && baseStep.stepNumber === 3, "step_fields_are_readonly");
            factory.setVisible(step, false);
            factory.setVisible(step, false);
            factory.setVisible(step, true);
            verify(visibilityChanges === 2 && baseStep.visible, "visibility_change_notification");
            step.linkActionTriggered();
            verify(links === 1, "base_link_action_signal");
            const owner = ownerFactory.createObject(check);
            ownedStep = owner.thickness(resin, "FLGPBK05", 0.1, 1);
            ownedModel = ownedStep.layerThicknessSelectionModel;
            owner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 400
        onTriggered: {
            try {
                if (check.phase === 0) {
                    check.verify(section.status === Loader.Ready && section.item && section.item.implicitHeight > 0,
                        "original_step_component_loaded");
                    const card = check.step.layerThicknessSelectionModel.cardList[1];
                    const item = check.visual(section.item, card);
                    check.verify(item && item.width > 0 && item.height > 0, "original_step_card_geometry");
                    item.clicked();
                    check.verify(check.factory.selectedThickness(check.step) === 0.05 && check.changes === 1
                        && check.clicks === 1, "original_step_click_forwards_selection");
                    item.clicked();
                    check.verify(check.changes === 1 && check.clicks === 2, "repeated_click_is_only_click");
                    check.verify(check.ownedStep === null && check.ownedModel === null, "step_owner_destroys_current_model");
                    check.oldModel = check.step.layerThicknessSelectionModel;
                    check.verify(!check.factory.configureThickness(check.step, check.resin, "FLGPBK05", 0.1, -1)
                        && check.factory.error === "InvalidJobSetupStepNumber"
                        && check.step.layerThicknessSelectionModel === check.oldModel, "invalid_update_preserves_state");
                    check.verify(check.factory.configureThickness(check.step, check.powder, "FLP12W01", 0.11, 4)
                        && check.factory.error === "" && check.step.stepNumber === 4
                        && check.step.learnMoreLinkUrl === "" && check.factory.selectedThickness(check.step) === 0.11,
                        "powder_step_transition");
                    check.verify(check.oldModel.cardList.length === 3 && check.changes === 2 && check.replacements === 1,
                        "replaced_model_survives_stack_transition");
                    check.oldModel.qml_selectCard(check.oldModel.cardList[2]);
                    check.verify(check.changes === 2 && check.clicks === 2
                        && check.factory.selectedThickness(check.step) === 0.11, "old_model_is_disconnected");
                    check.phase = 1;
                    settle.start();
                } else if (check.phase === 1) {
                    const texts = [];
                    check.visibleTexts(section.item, texts);
                    check.verify(texts.some(value => value.startsWith("0.110")), "original_step_replaces_cards");
                    check.verify(check.factory.configureThickness(check.step, check.resin, "FLXXXX99", null, 5),
                        "empty_material_step_update");
                    check.verify(check.step.layerThicknessSelectionModel.cardList.length === 0
                        && check.factory.selectedThickness(check.step) == null, "empty_step_has_no_selected_thickness");
                    check.phase = 2;
                    settle.start();
                } else {
                    const texts = [];
                    check.visibleTexts(section.item, texts);
                    check.verify(texts.includes("Layer thickness options are based on the available Print Settings."),
                        "original_step_empty_state");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "step_changes_preserve_active_scene");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
