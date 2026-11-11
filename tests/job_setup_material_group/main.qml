import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import UI 1.1 as UI
import UI.JobSetup 1.0 as Job

Window {
    id: check
    width: 650
    height: 450
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    // Explicit presentation/order policy and real cross-machine versions test
    // the group contract; machine-specific catalog filtering remains separate.
    readonly property var presentation: ({title: "Standard", description: "Grouped native version fixture",
        iconUrl: "", learnMoreUrl: "", isCustom: false})
    property Job.MaterialGroupCardModel group
    property Job.MaterialCardModel material: group
    property Job.JobSetupCardModel baseCard: group
    property Job.MaterialGroupCardModel ownedGroup
    property Job.GroupedMaterialModel ownedShade
    property Job.MaterialVersionModel ownedVersion
    readonly property var visibleShades: group ? Array.from(group.groupedMaterialModels).map(value => value.materialShade) : []
    property var events: []
    property int indexChanges: 0
    property string activeId: ""
    property var sources: []
    property int phase: 0
    Column {
        anchors.fill: parent
        Loader {
            width: parent.width
            height: 200
            active: check.group !== null
            sourceComponent: Job.JobSetupCardContents { cardModel: check.group }
        }
        Loader {
            id: selectors
            active: check.group !== null && check.phase > 0
            sourceComponent: Column {
                property alias versionSelector: versionBox
                property alias shadeSelector: shadeBox
                UI.BaseComboBox {
                    id: versionBox
                    model: check.group.versionModels.map(value => ({text: value.versionString, enabled: true}))
                }
                UI.BaseComboBox {
                    id: shadeBox
                    model: check.group.groupedMaterialModels.map(value => ({text: value.materialShade, icon: value.dropletUrl, enabled: true}))
                }
                // Upstream binding components; full selectors still require
                // the not-yet-implemented MaterialSelectionModel.
                UI.TwoWayBinding { model: check.group; modelProperty: "versionSelectionIndex"; view: versionBox; viewProperty: "currentIndex" }
                UI.TwoWayBinding { model: check.group; modelProperty: "groupSelectionIndex"; view: shadeBox; viewProperty: "currentIndex" }
            }
        }
    }
    Connections {
        target: check.group
        function onMaterialChanged() { check.events.push("material"); }
        function onVersionChanged() { check.events.push("version"); }
        function onGroupSelectionIndexChanged() { ++check.indexChanges; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_group",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, events: events, visible: visibleShades,
            versionIndex: group ? group.versionSelectionIndex : -1,
            groupIndex: group ? group.groupSelectionIndex : -1,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function selected(code) { verify(factory.selectedMaterialCode(group) === code, "native_selected_material_identity"); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const black = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [], versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            const white = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [], versioned_material_code: "FLGPWH05", layer_thickness_mm: 0.1});
            const legacy = resolver.resolve({machine_type_id: "FORM-3-1", required_capabilities: [], versioned_material_code: "FLGPWH41", layer_thickness_mm: 0.1});
            verify(black && white && legacy, "native_group_profile_sources");
            sources = [black, white, legacy];
            const shades = [
                {materialShade: "Black", dropletUrl: "qrc:/lib/UI/icons/resin_droplets/FLGPBK.svg", profiles: [black]},
                {materialShade: "White", dropletUrl: "qrc:/lib/UI/icons/resin_droplets/FLGPWH.svg", profiles: [white, legacy]}
            ];
            group = factory.materialGroup(shades, presentation, "FLGPBK05");
            verify(group && material && baseCard && factory.error === "", "typed_group_card_inheritance");
            verify(group.isGroupCard && !group.isCustom && group.versionModels.length === 2
                && group.versionModels[0].versionString === "V4.1" && group.versionModels[1].versionString === "V5",
                "native_group_version_union_and_order");
            verify(group.groupedMaterialModels[0] instanceof Job.GroupedMaterialModel
                && group.groupedMaterialModels[0].dropletUrl.toString() === shades[0].dropletUrl,
                "typed_group_shade_presentation");
            verify(visibleShades.join(",") === "Black,White" && group.versionSelectionIndex === 1 && group.groupSelectionIndex === 0,
                "initial_group_selection");
            selected("FLGPBK05");
            events = [];
            group.versionSelectionIndex = 0;
            selected("FLGPWH41");
            verify(events.join(",") === "material,version" && visibleShades.join(",") === "White"
                && group.groupSelectionIndex === 0, "version_falls_back_and_notifies_in_order");
            events = [];
            const previousIndexChanges = indexChanges;
            group.versionSelectionIndex = 1;
            selected("FLGPWH05");
            verify(events.join(",") === "version" && visibleShades.join(",") === "Black,White"
                && group.groupSelectionIndex === 1 && indexChanges === previousIndexChanges + 1,
                "version_retains_compatible_shade");
            events = [];
            group.groupSelectionIndex = 0;
            selected("FLGPBK05");
            verify(events.join(",") === "material,version", "shade_change_notifies_full_material_identity");
            events = [];
            group.groupSelectionIndex = 0;
            group.groupSelectionIndex = -1;
            group.groupSelectionIndex = 2;
            group.versionSelectionIndex = -1;
            group.versionSelectionIndex = 2;
            verify(events.length === 0, "group_repeat_and_bounds");
            group.versionChanged();
            group.materialChanged();
            verify(events.join(",") === "version,material", "inherited_and_derived_signal_invocation");
            events = [];
            verify(factory.materialGroup([], presentation, "") === null && factory.error === "ExpectedMaterialShades",
                "empty_group_rejected");
            verify(factory.materialGroup([shades[0], shades[0]], presentation, "") === null
                && factory.error === "DuplicateMaterialShadeFamily", "duplicate_shade_family_rejected");
            verify(factory.materialGroup(shades, presentation, "FLGPBK41") === null
                && factory.error === "UnknownMaterialCardVersion", "missing_group_identity_rejected");
            verify(factory.selectedMaterialCode(foreign) === "" && factory.error === "ExpectedMaterialCard",
                "foreign_material_card_rejected");
            const grey = resolver.resolve({machine_type_id: "FORM-3-1", required_capabilities: [],
                versioned_material_code: "FLGPGR41", layer_thickness_mm: 0.1});
            verify(grey, "native_fallback_alternative");
            sources.push(grey);
            const multi = [...shades, {materialShade: "Grey", dropletUrl: "", profiles: [grey]}];
            const fallback = factory.materialGroup(multi, presentation, "FLGPBK05");
            verify(fallback, "multiple_fallback_candidates");
            fallback.versionSelectionIndex = 0;
            verify(factory.selectedMaterialCode(fallback) === "FLGPWH41"
                && fallback.groupedMaterialModels.map(value => value.materialShade).join(",") === "White,Grey",
                "first_compatible_shade_fallback");
            const owner = ownerFactory.createObject(check);
            ownedGroup = owner.materialGroup(shades, presentation, "FLGPWH41");
            ownedShade = ownedGroup.groupedMaterialModels[0];
            ownedVersion = ownedGroup.versionModels[0];
            owner.destroy();
            phase = 1;
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 200
        onTriggered: {
            try {
                if (check.phase === 1) {
                    check.verify(check.ownedGroup === null && check.ownedShade === null && check.ownedVersion === null,
                        "group_owned_child_cleanup");
                    selectors.item.versionSelector.currentIndex = 0;
                    check.phase = 2;
                    settle.start();
                } else if (check.phase === 2) {
                    check.verify(check.group.versionSelectionIndex === 0 && check.visibleShades.join(",") === "White",
                        "upstream_version_binding_and_filtered_model");
                    check.selected("FLGPWH41");
                    selectors.item.versionSelector.currentIndex = 1;
                    check.phase = 3;
                    settle.start();
                } else {
                    check.verify(check.group.versionSelectionIndex === 1 && check.visibleShades.join(",") === "Black,White",
                        "upstream_version_binding_restores_union");
                    check.selected("FLGPWH05");
                    check.verify(selectors.item.shadeSelector.currentIndex === check.group.groupSelectionIndex
                        && check.group.groupSelectionIndex === 1, "upstream_shade_binding_retains_selection");
                    for (const source of check.sources)
                        check.verify(source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "group_preserves_registry");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId, "group_preserves_active_scene");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
}
