import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job
import Core.UI 1.0 as CoreUI

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    color: "white"
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    property Job.MaterialSelectionModel selection
    property Job.MaterialGroupCardModel group
    property Job.MaterialCardModel clearCard
    property Job.MaterialGroupCardModel sourceGroup
    property Job.MaterialSelectionModel ownedSelection
    property Job.MaterialCategoryModel ownedCategory
    property Job.MaterialCardModel ownedCard
    property Job.MaterialVersionModel ownedVersion
    property var sources: []
    property var events: []
    property var forwarded: []
    property int refreshes: 0
    property int phase: 0
    property string activeId: ""
    Rectangle { anchors.fill: parent; color: "white" }
    Loader {
        id: selector
        anchors.fill: parent
        anchors.margins: 20
        active: check.phase > 0
        sourceComponent: Job.MaterialSelectionItem {
            materialSelectionModel: check.selection
            materialCategoryFilters: ["Standard", "Engineering", "Secondary", "Unavailable"]
            printerMaterialButtonUrl: ""
        }
    }
    Connections {
        target: check.selection
        function onCardsSelectionChanged() { check.events.push("selection"); }
        function onCardClicked() { check.events.push("click"); }
        function onVersionSelected(version) { check.events.push("version"); }
        function onForceRefresh() { ++check.refreshes; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_selection",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, events: events, forwarded: forwarded,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function selected(code) { verify(factory.selectedMaterialCode(selection) === code, "committed_native_material_identity"); }
    function descendants(item, predicate) {
        let found = predicate(item) ? [item] : [];
        for (const child of item.children || []) found = found.concat(descendants(child, predicate));
        return found;
    }
    function cardViews() {
        return descendants(selector.item, item => item.cardModel !== undefined && item.selected !== undefined
            && typeof item.clicked === "function");
    }
    function viewFor(card) { return cardViews().find(item => item.cardModel === card); }
    function versionBox() {
        return descendants(selector.item, item => item.cardModel === group && item.objectName === "_versionSelectBox")[0];
    }
    function shadeBox() {
        return descendants(selector.item, item => item.cardModel === group && item.currentIndex !== undefined
            && item.objectName !== "_versionSelectBox")[0];
    }
    function filterButton(name) {
        return descendants(selector.item, item => item.categoryName === name && typeof item.clicked === "function")[0];
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            verify(CoreUI.PreFormURLs.formXMaterials === "https://formlabs.com/materials/form-x", "upstream_form_x_link_constant");
            function resolve(machine, code) {
                return resolver.resolve({machine_type_id: machine, required_capabilities: [],
                    versioned_material_code: code, layer_thickness_mm: 0.1});
            }
            const black = resolve("FORM-4-0", "FLGPBK05");
            const white = resolve("FORM-4-0", "FLGPWH05");
            const legacy = resolve("FORM-3-1", "FLGPWH41");
            const clear = resolve("FORM-4-0", "FLGPCL05");
            verify(black && white && legacy && clear, "native_selection_sources");
            sources = [black, white, legacy, clear];
            // Cross-machine profiles and category/presentation are explicit
            // fixtures. Production machine eligibility policy remains separate.
            const presentation = {title: "Standard", description: "Grouped material fixture",
                iconUrl: "", learnMoreUrl: "", isCustom: false};
            sourceGroup = factory.materialGroup([
                {materialShade: "Black", dropletUrl: "qrc:/lib/UI/icons/resin_droplets/FLGPBK.svg", profiles: [black]},
                {materialShade: "White", dropletUrl: "qrc:/lib/UI/icons/resin_droplets/FLGPWH.svg", profiles: [white, legacy]}
            ], presentation, "FLGPBK05");
            const sourceClear = factory.materialCard([clear], Object.assign({}, presentation, {title: "Clear"}), "");
            const categories = [{categoryName: "Standard", cardModels: [sourceGroup]},
                {categoryName: "Engineering", cardModels: [sourceClear]},
                {categoryName: "Secondary", cardModels: [sourceGroup]}];
            selection = factory.materialSelection(categories, "FLGPWH41");
            verify(selection && factory.error === "" && selection.categoryModels.length === 3
                && selection.listModels.length === 3, "typed_material_selection_and_flat_list");
            group = selection.categoryModels[0].cardModels[0];
            clearCard = selection.categoryModels[1].cardModels[0];
            verify(selection.categoryModels[0] instanceof Job.MaterialCategoryModel
                && selection.categoryModels[0].categoryName === "Standard"
                && selection.listModels[0] === group && selection.listModels[1] === clearCard,
                "category_and_flat_list_share_stable_owned_cards");
            verify(group !== sourceGroup && factory.selectedMaterialCode(group) === "FLGPWH41"
                && factory.selectedMaterialCode(sourceGroup) === "FLGPBK05", "snapshot_selection_and_source_isolation");
            verify(selection.qml_isGroupCardSelected(group) && selection.qml_isGroupCardSelected(sourceGroup)
                && selection.qml_isCardSelected(group) && !selection.qml_isCardSelected(sourceGroup)
                && !selection.qml_isCardSelected(clearCard), "full_code_and_current_shade_predicates");
            const unknown = factory.materialSelection(categories, "FLGPBK41");
            verify(unknown && !unknown.qml_isGroupCardSelected(unknown.listModels[0])
                && factory.selectedMaterialCode(unknown) === "FLGPBK41", "missing_full_version_has_no_group_highlight");
            const empty = factory.materialSelection([], "");
            verify(empty && empty.categoryModels.length === 0 && empty.listModels.length === 0
                && !empty.qml_isCardSelected(null) && !empty.qml_isGroupCardSelected(null), "empty_selection_and_null_guards");
            empty.qml_selectMaterial(null);
            empty.qml_selectGroup(null);
            verify(factory.materialSelection([{categoryName: 3, cardModels: []}], "") === null
                && factory.error === "InvalidMaterialCategory", "invalid_category_rejected");
            verify(factory.materialSelection([{categoryName: "Bad", cardModels: [foreign]}], "") === null
                && factory.error === "ExpectedMaterialCard", "foreign_category_card_rejected");
            for (const category of selection.categoryModels)
                category.versionSelected.connect(version => forwarded.push(version));
            events = [];
            selection.qml_selectMaterial(clearCard);
            selected("FLGPCL05");
            verify(events.join(",") === "selection,click", "changed_card_commit_signal_order");
            events = [];
            selection.qml_selectMaterial(clearCard);
            verify(events.join(",") === "click", "repeated_card_click_still_emitted");
            events = [];
            const externalVersion = sourceClear.versionModels[0];
            selection.qml_selectVersion(clearCard, externalVersion);
            verify(events.join(",") === "click,version" && forwarded.length === 3
                && forwarded.every(version => version === externalVersion), "typed_version_broadcast_and_category_forwarding");
            events = [];
            selection.categoryModels[1].onVersionSelected(externalVersion);
            verify(events.length === 0 && forwarded.length === 4 && forwarded[3] === externalVersion,
                "category_slot_forwards_locally_without_recommitting");
            const externalWhite = factory.materialCard([white, legacy],
                Object.assign({}, presentation, {title: "White"}), "FLGPWH05");
            const externalLegacy = externalWhite.versionModels[1];
            selection.qml_selectVersion(externalWhite, externalLegacy);
            selected("FLGPWH41");
            verify(events.join(",") === "selection,click,version" && externalWhite.versionSelectionIndex === 1
                && forwarded.length === 7 && forwarded.slice(4).every(version => version === externalLegacy),
                "explicit_version_commit_updates_card_then_broadcasts_exact_argument");
            events = [];
            selection.qml_selectVersion(clearCard, sourceGroup.versionModels[0]);
            verify(events.length === 0, "foreign_version_does_not_commit");
            selection.qml_forceRefresh();
            verify(refreshes === 1, "refresh_request_signal");
            selection.qml_selectGroup(group);
            selected("FLGPWH41");
            const owner = ownerFactory.createObject(check);
            ownedSelection = owner.materialSelection(categories, "FLGPBK05");
            ownedCategory = ownedSelection.categoryModels[0];
            ownedCard = ownedCategory.cardModels[0];
            ownedVersion = ownedCard.versionModels[0];
            owner.destroy();
            events = [];
            phase = 1;
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 250
        onTriggered: {
            try {
                if (check.phase === 1) {
                    check.verify(check.ownedSelection === null && check.ownedCategory === null
                        && check.ownedCard === null && check.ownedVersion === null, "selection_owned_tree_cleanup");
                    check.verify(selector.status === Loader.Ready && check.cardViews().length === 2
                        && check.viewFor(check.group).selected && !check.viewFor(check.clearCard).selected,
                        "original_material_grid_dedup_and_highlight");
                    check.verify(check.filterButton("Standard").enabled && !check.filterButton("Unavailable").enabled,
                        "original_category_filter_availability");
                    check.verify(check.versionBox().currentIndex === 0 && check.shadeBox().count === 1,
                        "original_version_and_shade_selectors_loaded");
                    check.versionBox().currentIndex = 1;
                    check.phase = 2;
                } else if (check.phase === 2) {
                    check.verify(check.factory.selectedMaterialCode(check.group) === "FLGPWH05"
                        && check.events.length === 0 && check.shadeBox().currentIndex === 1,
                        "version_binding_preserves_white_without_early_commit");
                    check.selected("FLGPWH41");
                    check.versionBox().activated(1);
                    check.selected("FLGPWH05");
                    check.verify(check.events.join(",") === "selection,click", "original_version_activation_commits_current_shade");
                    check.events = [];
                    check.shadeBox().currentIndex = 0;
                    check.phase = 3;
                } else if (check.phase === 3) {
                    check.selected("FLGPWH05");
                    check.shadeBox().activated(0);
                    check.selected("FLGPBK05");
                    check.verify(check.events.join(",") === "selection,click", "original_shade_activation_commits_native_identity");
                    check.events = [];
                    check.viewFor(check.clearCard).clicked();
                    check.selected("FLGPCL05");
                    check.verify(check.viewFor(check.clearCard).selected && !check.viewFor(check.group).selected,
                        "original_card_click_updates_highlight");
                    check.filterButton("Engineering").clicked();
                    check.phase = 4;
                } else if (check.phase === 4) {
                    check.verify(check.cardViews().length === 1 && check.cardViews()[0].cardModel === check.clearCard,
                        "original_category_filter_hides_other_cards");
                    check.filterButton("Engineering").clicked();
                    check.phase = 5;
                } else if (check.phase === 5) {
                    check.verify(check.cardViews().length === 2, "original_category_filter_clear_restores_cards");
                    check.verify(check.factory.selectedMaterialCode(check.sourceGroup) === "FLGPBK05",
                        "selection_does_not_mutate_caller_cards");
                    for (const source of check.sources)
                        check.verify(source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "selection_preserves_registry");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "selection_preserves_active_scene");
                    check.versionBox().popup.open();
                    check.phase = 6;
                } else {
                    check.verify(check.versionBox().popup.visible && check.viewFor(check.group).active
                        && check.versionBox().displayText === "V5" && check.shadeBox().displayText === "Black",
                        "original_expanded_card_and_version_popup");
                    const args = Qt.application.arguments;
                    const output = args.indexOf("--screenshot");
                    if (output >= 0) {
                        check.verify(output + 1 < args.length, "missing_screenshot_path");
                        check.verify(check.contentItem.grabToImage(result => {
                            try {
                                check.verify(result.saveToFile(args[output + 1]), "screenshot_save");
                                Qt.exit(0);
                            } catch (error) { check.fail(error); }
                        }), "screenshot_capture");
                    } else Qt.exit(0);
                    return;
                }
                settle.start();
            } catch (error) { check.fail(error); }
        }
    }
}
