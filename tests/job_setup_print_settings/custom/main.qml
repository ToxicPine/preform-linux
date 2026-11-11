import QtQuick
import QtQuick.Window
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import Task 1.0 as Task
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 700
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    readonly property var identifier: ({machine_type_id: "FORM-4-0", required_capabilities: [],
        versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.025})
    property var custom
    property var task
    property var oldSelection
    property var oldHash
    property Job.GenericJobSetupSelectionModel model
    property string activeId
    property int phase: 0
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
                testAutomationBaseName: "jobSetupCustomPrintSettings"
            }
        }
    }
    function visibleTexts(item, result) {
        if (item.visible && item.opacity > 0 && typeof item.text === "string") result.push(item.text);
        for (const child of item.children) visibleTexts(child, result);
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_settings_custom",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, titles: model ? model.cardList.map(value => value.title) : [],
            selected: model ? model.cardList.map(value => model.qml_isCardSelected(value)) : [],
            profileName: custom ? custom.name : "", material: custom ? custom.versionedMaterialCode : "",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            if (phase === 3) { openStored(status); return; }
            phase = 2;
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "store_native_custom_profile");
            const selected = Settings.Registry.qml_findPrintSetting(custom.id);
            model = factory.printSettings(identifier, selected, true);
            verify(model && factory.error === "", "native_custom_cards");
            let card = null;
            for (const value of model.cardList) if (value.title === "Custom λ") card = value;
            verify(card && model.qml_isCardSelected(card), "custom_native_snapshot_selected");
            verify(card.description === "Profile snapshot fixture" && card.badgeIconUrl.toString() === ""
                && card.subInfo === selected.versionString && selected.materialIconColor === "none"
                && !card.color.valid, "custom_presentation");
            verify(card.subTitle === "" && card.subTitleIconUrl.toString() === "", "closed_custom_has_no_subtitle");
            verify(/^[0-9a-f]{6}$/i.test(card.bottomRightCornerLabel)
                && card.bottomRightCornerLabel !== oldHash, "native_custom_content_hash");
            const before = factory.selectedPrintSetting(model);
            selected.name = "Changed external wrapper";
            verify(card.title === "Custom λ" && factory.selectedPrintSetting(model).qml_equalTo(before),
                "card_retains_full_snapshot");
            const changed = factory.printSettings(identifier, selected, true);
            verify(changed.cardList.every(value => !changed.qml_isCardSelected(value)),
                "same_uuid_with_changed_content_is_not_equal");
            verify(factory.selectedPrintSetting(changed).name === "Changed external wrapper",
                "unsaved_selection_retains_native_value");
            let changes = 0;
            let clicks = 0;
            model.selectionChanged.connect(() => ++changes);
            model.cardClicked.connect(() => ++clicks);
            const official = model.cardList.find(value => value !== card);
            verify(official, "official_alternative");
            model.qml_selectCard(official);
            model.qml_selectCard(card);
            model.qml_selectCard(card);
            verify(changes === 2 && clicks === 3 && factory.selectedPrintSetting(model).qml_equalTo(before),
                "custom_selection_round_trip");
            verify(oldSelection.cardList.every(value => !oldSelection.qml_isCardSelected(value)),
                "old_unregistered_model_does_not_refresh_implicitly");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId,
                "custom_choice_preserves_active_scene");
            custom = resolver.resolve(identifier).qml_copyAndMakeCustom();
            custom.name = "Open λ";
            const fields = custom.publicFields;
            const open = fields.find(value => value.categoryKey === "Core_Scene" && value.key === "open_material_enabled");
            verify(open, "native_open_material_field");
            open.value = true;
            custom.qml_setPublicFields(fields);
            verify(custom.isOpenMaterial && custom.versionedMaterialCode !== identifier.versioned_material_code,
                "open_profile_has_native_material_family");
            phase = 3;
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    }
    function openStored(status) {
        verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "store_native_open_profile");
        const selected = Settings.Registry.qml_findPrintSetting(custom.id);
        const request = {machine_type_id: "FORM-4-0", required_capabilities: [],
            versioned_material_code: selected.versionedMaterialCode,
            layer_thickness_mm: selected.layerThicknessAsDouble};
        model = factory.printSettings(request, selected, true);
        verify(model && factory.error === "", "open_profile_native_cards");
        const card = model.cardList.find(value => value.title === "Open λ");
        verify(card && model.qml_isCardSelected(card), "open_profile_selected_in_native_family");
        verify(card.subTitle === selected.baseMaterial.material_Scene.identifier_materialName
            && card.subTitleIconUrl.toString() === "qrc:/lib/UI/icons/resin_droplets/FLGPBK.svg",
            "derived_open_profile_base_subtitle");
        verify(factory.selectedPrintSetting(model).qml_equalTo(selected), "open_native_selection_snapshot");
        verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "open_choice_preserves_active_scene");
        rendered.start();
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const profile = resolver.resolve(identifier);
            verify(profile, "native_source_profile");
            const original = factory.printSettings(identifier, profile, true);
            verify(original && factory.error === "", "original_native_cards");
            oldHash = original.cardList.find(value => original.qml_isCardSelected(value)).bottomRightCornerLabel;
            custom = profile.qml_copyAndMakeCustom();
            verify(custom && custom.id !== profile.id, "native_custom_copy");
            custom.name = "Custom λ";
            custom.description = "Profile snapshot fixture";
            oldSelection = factory.printSettings(identifier, custom, true);
            verify(oldSelection && factory.error === ""
                && oldSelection.cardList.every(value => !oldSelection.qml_isCardSelected(value)),
                "unregistered_custom_value_is_not_uuid_matched");
            const retained = factory.selectedPrintSetting(oldSelection);
            verify(retained.qml_equalTo(custom), "unregistered_custom_snapshot");
            custom.name = "Mutation after snapshot";
            verify(factory.selectedPrintSetting(oldSelection).name === "Custom λ"
                && !factory.selectedPrintSetting(oldSelection).qml_equalTo(custom), "unsaved_snapshot_is_immutable");
            custom.name = "Custom λ";
            phase = 1;
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
            verify(task, "custom_store_task");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: rendered
        interval: 300
        onTriggered: {
            try {
                const grid = gridLoader.item;
                check.verify(grid && grid.count === check.model.cardList.length
                    && grid.width > 0 && grid.height > 0, "original_custom_grid_geometry");
                const texts = [];
                check.visibleTexts(grid, texts);
                check.verify(texts.includes("Open λ")
                    && texts.includes(check.model.cardList.find(value => value.title === "Open λ").subTitle),
                    "original_open_card_renders_title_and_subtitle");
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
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
