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
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    property Job.LayerThicknessSelectionModel model
    property Job.GenericJobSetupSelectionModel genericModel: model
    property Job.JobSetupCardModel firstCard
    property Job.LayerThicknessSelectionModel retainedModel
    property Job.JobSetupCardModel retainedCard
    property var events: []
    property int phase: 0
    property int expectedCount: 0
    readonly property var grid: gridLoader.item
    readonly property Component ownerFactory: Component { Native.JobSetupSelectionFactory {} }
    Columns.GridRoot {
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: gridLoader
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: item ? item.implicitHeight : 0
            active: check.genericModel !== null
            sourceComponent: Job.GenericCardGrid {
                selectionModel: check.genericModel
                availableGridColumns: 12
                testAutomationBaseName: "jobSetupThickness"
            }
        }
    }
    Connections {
        target: check.model
        function onSelectionChanged() { check.events.push("selection"); }
        function onCardClicked() { check.events.push("click"); }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_choices",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0, count: expectedCount}));
        Qt.exit(1);
    }
    function icon(mm) {
        const examples = [[0.16, "160"], [0.1, "100"], [0.05, "50"], [0.025, "25"]];
        let best = examples[0];
        for (const value of examples) if (Math.abs(value[0] - mm) < Math.abs(best[0] - mm)) best = value;
        return "qrc:/lib/UI/icons/JobSetup/thickness_" + best[1] + ".svg";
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
    function cardVisual(item, card) {
        if (typeof item.clicked === "function" && typeof item.selected === "boolean" && hasCard(item, card)) return item;
        for (const child of item.children) {
            const result = cardVisual(child, card);
            if (result) return result;
        }
        return null;
    }
    Component.onCompleted: {
        try {
            const args = Qt.application.arguments;
            const decimal = args.indexOf("--decimal-point");
            if (decimal >= 0) verify(decimal + 1 < args.length && Qt.locale().decimalPoint === args[decimal + 1],
                "requested_locale_active");
            verify(factory.thicknesses(null, "FLGPBK05", null) === null
                && factory.error === "ExpectedMachineTypeModel", "reject_invalid_machine");
            let machine = null;
            for (const value of Plugins.Manager.machineTypes) {
                const id = resolver.machineIdentifier(value);
                if (id.machine_type_id === "FORM-4-0" && id.required_capabilities.length === 0) machine = value;
            }
            verify(machine !== null, "native_machine_model");
            verify(factory.thicknesses(machine, "FLGPBK05", -1) === null
                && factory.error === "InvalidLayerThicknessChoice", "reject_invalid_thickness");
            const profiles = resolver.availableProfiles(machine).filter(value => value.versionedMaterialCode === "FLGPBK05");
            const numeric = [...new Set(profiles.filter(value => !value.isAdaptiveThickness).map(value => value.layerThicknessAsDouble))]
                .sort((left, right) => right - left);
            const adaptive = profiles.some(value => value.isAdaptiveThickness);
            verify(numeric.length >= 2, "native_thickness_choices");
            model = factory.thicknesses(machine, "FLGPBK05", numeric[0]);
            verify(model && genericModel === model && factory.error === "", "typed_selection_inheritance");
            const choices = model.cardList;
            expectedCount = numeric.length + Number(adaptive);
            verify(choices.length === expectedCount, "deduplicated_native_choices");
            firstCard = choices[0];
            verify(firstCard !== null && model.qml_isCardSelected(firstCard), "typed_card_selection");
            for (let i = 0; i < numeric.length; ++i) {
                const card = choices[i];
                verify(card.title === numeric[i].toLocaleString(Qt.locale(), 'f', 3) + "\u00a0mm",
                    "locale_and_nonbreaking_unit");
                verify(card.iconUrl.toString() === icon(numeric[i]), "upstream_thickness_icon");
                const description = numeric.length < 3 ? "" : i === 0 ? "Fastest" : i === numeric.length - 1 ? "Finest Features" : "";
                verify(card.description === description, "upstream_extreme_descriptions");
                verify(!card.color.valid && card.cardTags.length === 0 && card.subTitle === ""
                    && card.subInfo === "" && card.badgeIconUrl.toString() === ""
                    && card.learnMoreUrl.toString() === "", "empty_optional_presentation_fields");
            }
            if (adaptive) {
                const card = choices[numeric.length];
                verify(card.title === "Adaptive" && card.description === "Varies layer thickness according to part geometry"
                    && card.iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/thickness_adaptive.svg", "adaptive_card");
                const adaptiveModel = factory.thicknesses(machine, "FLGPBK05", "ADAPTIVE");
                verify(adaptiveModel.qml_isCardSelected(adaptiveModel.cardList[numeric.length]), "retained_adaptive_selection");
            }
            const originalTitle = firstCard.title;
            try { firstCard.title = "Changed readonly card"; } catch (error) {}
            verify(firstCard.title === originalTitle, "readonly_card_presentation");
            phase = 1;
            model.qml_selectCard(firstCard);
            verify(JSON.stringify(events) === '["click"]', "repeated_selection_only_clicks");
            model.qml_selectCard(choices[1]);
            verify(JSON.stringify(events) === '["click","selection","click"]'
                && !model.qml_isCardSelected(firstCard) && model.qml_isCardSelected(choices[1]), "selection_signal_order");
            model.qml_selectCard(null);
            // The upstream method takes JobSetupCardModel*, not arbitrary QObject*.
            verify(!model.qml_isCardSelected(null) && events.length === 3, "null_card_is_silent");
            const other = factory.thicknesses(machine, "FLGPBK05", numeric[1]);
            verify(!model.qml_isCardSelected(other.cardList[1]), "foreign_card_not_owned");
            model.qml_selectCard(other.cardList[1]);
            verify(events.length === 3 && model.qml_isCardSelected(choices[1]), "foreign_card_cannot_change_selection");
            const repaired = factory.thicknesses(machine, "FLGPBK05", 99);
            let closest = numeric[0];
            for (const value of numeric) if (Math.abs(value - 0.1) < Math.abs(closest - 0.1)) closest = value;
            verify(repaired.qml_isCardSelected(repaired.cardList[numeric.indexOf(closest)]), "unsupported_selection_repairs_to_default");
            const empty = factory.thicknesses(machine, "FLXXXX99", null);
            verify(empty && empty.cardList.length === 0 && factory.error === "", "unavailable_material_has_no_choices");
            const owner = ownerFactory.createObject(check);
            retainedModel = owner.thicknesses(machine, "FLGPBK05", null);
            retainedCard = retainedModel.cardList[0];
            verify(retainedCard !== null, "owned_child_card");
            owner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    }
    Timer {
        id: settle
        interval: 100
        onTriggered: {
            try {
                check.phase = 2;
                check.verify(grid.count === check.expectedCount && grid.columns > 0, "upstream_grid_delegates");
                const texts = [];
                check.visibleTexts(grid, texts);
                check.verify(texts.indexOf(check.firstCard.title) >= 0, "upstream_visible_card_title");
                check.verify(check.retainedModel === null && check.retainedCard === null,
                    "factory_owns_models_and_cards");
                const first = check.cardVisual(grid, check.firstCard);
                const second = check.cardVisual(grid, check.model.cardList[1]);
                check.verify(first && second && first.width > 0 && first.height > 0
                    && !first.selected && second.selected, "upstream_selected_card_geometry");
                first.clicked();
                check.verify(first.selected && !second.selected && check.events.length === 5,
                    "upstream_card_click_updates_selection");
                const args = Qt.application.arguments;
                if (args.indexOf("--screenshot") >= 0) capture.start();
                else Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer {
        id: capture
        interval: 250
        onTriggered: {
            try {
                const args = Qt.application.arguments;
                const output = args.indexOf("--screenshot");
                check.verify(output >= 0 && output + 1 < args.length, "missing_screenshot_path");
                check.verify(grid.grabToImage(function(result) {
                    try {
                        check.verify(result.saveToFile(args[output + 1]), "save_grid_image");
                        Qt.exit(0);
                    } catch (error) { check.fail(error); }
                }), "capture_grid_image");
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
