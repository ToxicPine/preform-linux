import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 700
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    property Job.GenericJobSetupSelectionModel model
    property Job.GenericJobSetupSelectionModel retainedModel
    property Job.JobSetupCardModel retainedCard
    property var expected: []
    property var events: []
    property string activeId
    property int phase: 0
    readonly property QtObject foreign: QtObject {}
    readonly property Component ownerFactory: Component { Native.JobSetupSelectionFactory {} }
    Columns.GridRoot {
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: gridLoader
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: item ? item.implicitHeight : 0
            active: check.model !== null
            sourceComponent: Job.GenericCardGrid {
                selectionModel: check.model
                availableGridColumns: 12
                maxCardsInARow: 2
                testAutomationBaseName: "jobSetupPrintSettings"
            }
        }
    }
    Connections {
        target: check.model
        function onSelectionChanged() { check.events.push("selection"); }
        function onCardClicked() { check.events.push("click"); }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        verify(index >= 0 && index + 1 < args.length, "missing_argument");
        return args[index + 1];
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_settings",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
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
            const identifier = {machine_type_id: argument("--machine"), required_capabilities: [],
                versioned_material_code: argument("--material"), layer_thickness_mm: Number(argument("--thickness"))};
            expected = resolver.sortedProfiles(identifier);
            verify(expected.length > 0 && resolver.error === "", "native_ordered_choices");
            model = factory.printSettings(identifier, null, true);
            verify(model && factory.error === "" && model.cardList.length === expected.length, "typed_native_card_model");
            for (let i = 0; i < expected.length; ++i) {
                const card = model.cardList[i];
                const profile = Settings.Registry.qml_findPrintSetting(expected[i].id);
                verify(card.title === profile.name && card.description === profile.description
                    && card.subInfo === profile.versionString, "native_card_text");
                verify(card.badgeIconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/FormlabsPrintSetting.svg"
                    && !card.color.valid, "official_profile_badge");
                verify(card.iconUrl.toString() === "" && card.learnMoreUrl.toString() === ""
                    && card.subTitle === "" && card.subTitleIconUrl.toString() === "", "standard_card_fields");
                verify(Array.from(card.cardTags).every(value => typeof value === "string")
                    && /^[0-9a-f]{6}$/i.test(card.bottomRightCornerLabel), "native_tags_and_content_hash");
                verify(model.qml_isCardSelected(card) === (i === 0), "native_recommended_selection");
            }
            const snapshot = factory.selectedPrintSetting(model);
            verify(snapshot && snapshot.qml_equalTo(Settings.Registry.qml_findPrintSetting(expected[0].id)),
                "native_selection_snapshot");
            snapshot.name = "Detached snapshot λ";
            verify(model.cardList[0].title === expected[0].name
                && factory.selectedPrintSetting(model).name === expected[0].name, "snapshot_does_not_mutate_card");
            model.qml_selectCard(model.cardList[0]);
            verify(JSON.stringify(events) === '["click"]', "repeated_click_signal");
            model.qml_selectCard(null);
            verify(!model.qml_isCardSelected(null) && JSON.stringify(events) === '["click"]', "reject_null_card");
            const hidden = factory.printSettings(identifier, null, false);
            verify(hidden.cardList.every(value => value.description === ""), "step_can_hide_legacy_descriptions");
            verify(factory.selectedPrintSetting(null) === null
                && factory.error === "ExpectedJobSetupSelectionModel", "reject_null_selection_model");
            verify(factory.selectedPrintSetting(foreign) === null
                && factory.error === "ExpectedJobSetupSelectionModel", "reject_foreign_selection_model");
            const emptyRequest = Object.assign({}, identifier, {versioned_material_code: "FLXXXX99"});
            const empty = factory.printSettings(emptyRequest, null, true);
            verify(empty && empty.cardList.length === 0 && factory.error === ""
                && factory.selectedPrintSetting(empty) === null && factory.error === "", "empty_native_choice_list");
            verify(factory.printSettings({}, null, true) === null && factory.error === "InvalidMaterialIdentifier",
                "invalid_identifier_is_rejected");
            const owner = ownerFactory.createObject(check);
            retainedModel = owner.printSettings(identifier, null, true);
            retainedCard = retainedModel.cardList[0];
            const survivor = owner.selectedPrintSetting(retainedModel);
            owner.destroy();
            verify(survivor.name === expected[0].name, "detached_snapshot_survives_owner");
            phase = 1;
            rendered.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: rendered
        interval: 300
        onTriggered: {
            try {
                check.verify(check.retainedModel === null && check.retainedCard === null, "owned_cards_destroyed");
                const grid = gridLoader.item;
                check.verify(grid && grid.count === check.expected.length && grid.width > 0 && grid.height > 0,
                    "original_grid_geometry");
                const texts = [];
                check.visibleTexts(grid, texts);
                check.verify(texts.includes(check.expected[0].name), "original_grid_renders_profile_title");
                const last = check.model.cardList[check.model.cardList.length - 1];
                const item = check.visual(grid, last);
                check.verify(item && item.width > 0 && item.height > 0, "original_card_geometry");
                item.clicked();
                check.verify(check.model.qml_isCardSelected(last) && item.selected,
                    "original_grid_click_updates_selection");
                const selected = check.factory.selectedPrintSetting(check.model);
                check.verify(String(selected.id) === String(check.expected[check.expected.length - 1].id),
                    "selected_native_profile_matches_clicked_card");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "card_selection_preserves_active_scene");
                const args = Qt.application.arguments;
                const output = args.indexOf("--screenshot");
                if (output >= 0) {
                    check.verify(output + 1 < args.length, "missing_screenshot_path");
                    check.verify(grid.grabToImage(result => {
                        try {
                            check.verify(result.saveToFile(args[output + 1]), "screenshot_save");
                            Qt.exit(0);
                        } catch (error) { check.fail(error); }
                    }), "screenshot_capture");
                } else Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
