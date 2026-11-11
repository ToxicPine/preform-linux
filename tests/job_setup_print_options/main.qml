import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import UI 1.1 as UI
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 1000
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    property Job.GenericJobSetupSelectionModel model
    property var optionCards: []
    property var source
    property int changes: 0
    property int clicks: 0
    property int phase: 0
    property var knobKeys: []
    property string activeId
    readonly property QtObject foreign: QtObject {}
    Columns.GridRoot {
        id: capture
        anchors.fill: parent
        numberOfColumns: 12
        Column {
            width: parent.width
            Loader {
                id: gridLoader
                width: parent.width
                height: item ? item.implicitHeight : 0
                active: check.model !== null
                sourceComponent: Job.GenericCardGrid {
                    selectionModel: check.model
                    availableGridColumns: 12
                    maxCardsInARow: 2
                    cardHeight: Job.JobSetupStyle.largeCardHeight
                    testAutomationBaseName: "jobSetupSeamline"
                }
            }
            Repeater {
                model: check.optionCards
                UI.Card {
                    required property int index
                    required property var modelData
                    width: 590
                    height: Job.JobSetupStyle.largeCardHeight
                    contentItem: Job.JobSetupCardContents {
                        cardModel: modelData
                        longBadgeIcon: index === 2
                    }
                }
            }
        }
    }
    Connections {
        target: check.model
        function onSelectionChanged() { ++check.changes; }
        function onCardClicked() { ++check.clicks; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_options",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, knobKeys: knobKeys, changes: changes, clicks: clicks,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function allFlags(profile) {
        const data = profile.qml_reduceToKnobs().getKeyValuePairs();
        const result = {};
        function walk(object, depth) {
            if (depth > 3 || object === null || typeof object !== "object") return;
            for (const key of Object.keys(object)) {
                const value = object[key];
                if (typeof value === "boolean") result[key] = value;
                else if (typeof value === "object") walk(value, depth + 1);
            }
        }
        walk(data, 0);
        knobKeys = Object.keys(result);
        return result;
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
    function visibleTexts(item, result) {
        if (item.visible && item.opacity > 0 && typeof item.text === "string") result.push(item.text);
        for (const child of item.children) visibleTexts(child, result);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            source = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            verify(source, "native_form4_profile");
            model = factory.seamline(true);
            verify(model && factory.error === "" && model.cardList.length === 2, "typed_seamline_model");
            const cards = model.cardList;
            verify(cards[0].title === "Minimize" && cards[1].title === "Center"
                && cards[0].description === "Only models larger than one LPU region will have a seamline artifact along the centerline."
                && cards[1].description === "Models crossing the centerline will have a seamline artifact. Prints slightly faster than Minimize mode.",
                "original_seamline_card_labels");
            verify(cards[0].iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/MinimizeSeamline.svg"
                && cards[1].iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/StandardSeamline.svg"
                && model.qml_isCardSelected(cards[0]) && !model.qml_isCardSelected(cards[1]), "seamline_initial_choice");
            optionCards = [factory.optionCard(0), factory.optionCard(1), factory.optionCard(2)];
            verify(optionCards.every(value => value !== null) && factory.error === "", "native_option_card_models");
            verify(optionCards[0].title === "Print Job Label"
                && optionCards[0].description === "Prints a plaque with your job name at the top of the build volume."
                && optionCards[0].iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/JobLabel.png",
                "job_label_card");
            verify(optionCards[1].title === "Optimized Settings for Build Platform 2 and Form Auto"
                && optionCards[1].description === "Optimize auto support and layout features to improve part releases with Build Platform 2 and Form Auto."
                && optionCards[1].iconUrl.toString() === "", "bp2_card");
            verify(optionCards[2].title === "Timelapse Recording"
                && optionCards[2].description.endsWith("Make sure your printer is connected to your Formlabs account and the camera is enabled.")
                && optionCards[2].badgeIconUrl.toString() === "qrc:/icons/print-settings-editor/experimental-tag",
                "timelapse_card");
            verify(factory.optionCard(99) === null && factory.error === "InvalidPrintOptionCard", "reject_invalid_card_kind");
            phase = 1;
            rendered.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: rendered
        interval: 300
        onTriggered: {
            try {
                const center = check.visual(gridLoader.item, check.model.cardList[1]);
                check.verify(center && center.width > 0 && center.height > 0, "original_seamline_grid_geometry");
                center.clicked();
                check.verify(center.selected && check.changes === 1 && check.clicks === 1, "original_grid_selects_center");
                const originalFlags = check.allFlags(check.source);
                const changed = check.factory.applyPrintOptions(check.source, check.model, true);
                check.verify(changed && check.factory.error === "", "native_option_application");
                const enabled = check.allFlags(changed);
                check.verify(enabled.senior_modelGalvoAssignment_enabled === false
                    && enabled.camera_timelapseVideo_enabled === true, "native_center_and_timelapse_knobs");
                check.verify(JSON.stringify(check.allFlags(check.source)) === JSON.stringify(originalFlags)
                    && check.source.qml_equalTo(Settings.Registry.qml_findPrintSetting(check.source.id)),
                    "source_profile_and_registry_are_unchanged");
                check.model.qml_selectCard(check.model.cardList[0]);
                const retained = check.factory.applyPrintOptions(changed, check.model, null);
                const retainedFlags = check.allFlags(retained);
                check.verify(retainedFlags.senior_modelGalvoAssignment_enabled === true
                    && retainedFlags.camera_timelapseVideo_enabled === true, "unsupported_timelapse_is_preserved");
                const disabled = check.factory.applyPrintOptions(retained, check.model, false);
                check.verify(check.allFlags(disabled).camera_timelapseVideo_enabled === false
                    && check.allFlags(retained).camera_timelapseVideo_enabled === true, "timelapse_change_is_detached");
                check.verify(String(changed.id) === String(check.source.id) && changed.name === check.source.name
                    && changed.version === check.source.version, "native_application_preserves_profile_identity");
                check.verify(check.factory.applyPrintOptions(check.source, check.model, "true") === null
                    && check.factory.error === "ExpectedTimelapseBoolean", "reject_non_boolean_timelapse");
                check.verify(check.factory.applyPrintOptions(check.foreign, check.model, null) === null
                    && check.factory.error === "ExpectedNativePrintSetting", "reject_non_native_profile");
                const texts = [];
                check.visibleTexts(capture, texts);
                check.verify(texts.includes("Minimize") && texts.includes("Center")
                    && check.optionCards.every(value => texts.includes(value.title)), "original_option_cards_render");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "option_changes_preserve_active_scene");
                const args = Qt.application.arguments;
                const output = args.indexOf("--screenshot");
                if (output >= 0) {
                    check.verify(output + 1 < args.length, "missing_screenshot_path");
                    check.verify(capture.grabToImage(result => {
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
