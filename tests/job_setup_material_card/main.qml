import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job

Window {
    id: check
    width: 650
    height: 350
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    // Presentation is explicit input; upstream rich material copy/category
    // extraction and machine-specific version filtering are separate work.
    readonly property var presentation: ({title: "Black", description: "Native material version fixture",
        iconUrl: "qrc:/lib/UI/icons/resin_droplets/FLGPBK.svg", learnMoreUrl: "", isCustom: false})
    property Job.MaterialCardModel card
    property Job.JobSetupCardModel baseCard: card
    property Job.MaterialCardModel ownedCard
    property Job.MaterialVersionModel ownedVersion
    property int changes: 0
    property string activeId: ""
    property var source
    Loader {
        id: contents
        anchors.fill: parent
        active: check.card !== null
        sourceComponent: Job.JobSetupCardContents { cardModel: check.card }
    }
    Connections { target: check.card; function onVersionChanged() { ++check.changes; } }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_card",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            changes: changes, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const metadata = factory.materialMetadata();
            verify(factory.error === "" && metadata.materials.length === 98, "native_consumables_catalog");
            const black = Array.from(metadata.materials).find(value => value.code === "FLGPBK");
            verify(black && black.name === "Black" && black.isPublic
                && black.iconLightTheme.kind === "DropletIcon"
                && black.iconLightTheme.fillColor === "#161F2B", "native_consumables_black");
            const whitePowder = Array.from(metadata.materials).find(value => value.code === "FLP12W");
            verify(whitePowder && whitePowder.name === "Nylon 12 White"
                && whitePowder.versions.length === 1 && whitePowder.versions[0].version === 1,
                "native_consumables_powder");
            black.name = "Local metadata copy";
            verify(black.name === "Local metadata copy"
                && Array.from(factory.materialMetadata().materials).find(value => value.code === "FLGPBK").name === "Black",
                "native_consumables_copy_isolation");
            source = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            const old = resolver.resolve({machine_type_id: "FORM-3-1", required_capabilities: [],
                versioned_material_code: "FLGPBK41", layer_thickness_mm: 0.1});
            verify(source && old, "native_material_version_sources");
            // These are real identities across machines; this fixture tests the
            // card contract, not a claim that one machine supports both versions.
            card = factory.materialCard([source, old, source], presentation, "FLGPBK41");
            verify(card && baseCard && card instanceof Job.MaterialCardModel && factory.error === "",
                "typed_material_card_inheritance");
            verify(baseCard.title === presentation.title && baseCard.description === presentation.description
                && baseCard.iconUrl.toString() === presentation.iconUrl, "inherited_material_presentation");
            verify(!card.isGroupCard && !card.isCustom && !card.isOpenMaterialCard
                && card.versionSelectionIndex === 1 && card.versionModels.length === 2,
                "ordinary_material_card_contract");
            verify(card.versionModels[0] instanceof Job.MaterialVersionModel
                && card.versionModels[0].versionString === "V5"
                && card.versionModels[1].versionString === "V4.1", "native_material_card_versions");
            card.versionSelectionIndex = 0;
            verify(card.versionSelectionIndex === 0 && changes === 1, "material_version_change");
            card.versionSelectionIndex = 0;
            card.versionSelectionIndex = -1;
            card.versionSelectionIndex = 2;
            verify(card.versionSelectionIndex === 0 && changes === 1, "material_version_bounds_and_repeat");
            card.versionSelectionIndex = 1;
            verify(changes === 2 && card.versionSelectionIndex === 1, "material_version_restore");
            const custom = Object.assign({}, presentation, {isCustom: true});
            verify(factory.materialCard([source], custom, "").isCustom, "material_custom_policy_input");
            verify(factory.materialCard([], presentation, "") === null
                && factory.error === "ExpectedMaterialVersions", "empty_material_versions_rejected");
            verify(factory.materialCard([foreign], presentation, "") === null
                && factory.error === "ExpectedNativePrintSetting", "foreign_material_version_rejected");
            verify(factory.materialCard([source], presentation, "FLGPBK41") === null
                && factory.error === "UnknownMaterialCardVersion", "unknown_material_selection_rejected");
            const invalid = Object.assign({}, presentation, {isCustom: "true"});
            verify(factory.materialCard([source], invalid, "") === null
                && factory.error === "InvalidMaterialCardPresentation", "invalid_material_policy_rejected");
            const white = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPWH05", layer_thickness_mm: 0.1});
            verify(white && factory.materialCard([source, white], presentation, "") === null
                && factory.error === "MixedMaterialCardFamilies", "mixed_material_family_rejected");
            verify(factory.materialCard([source], presentation, "").versionSelectionIndex === 0
                && factory.error === "", "material_default_and_error_recovery");
            const open = source.qml_copyAndMakeCustom();
            const fields = open.publicFields;
            const field = fields.find(value => value.categoryKey === "Core_Scene" && value.key === "open_material_enabled");
            verify(field, "native_open_material_field");
            field.value = true;
            open.qml_setPublicFields(fields);
            verify(open.versionedMaterialCode === "FLOPEN01"
                && factory.materialCard([open], custom, "").isOpenMaterialCard, "native_open_material_card_flag");
            const owner = ownerFactory.createObject(check);
            ownedCard = owner.materialCard([source], presentation, "");
            ownedVersion = ownedCard.versionModels[0];
            owner.destroy();
            cleanup.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: cleanup
        interval: 150
        onTriggered: {
            try {
                check.verify(contents.status === Loader.Ready && contents.item.implicitHeight > 0,
                    "upstream_card_contents_render");
                check.verify(check.ownedCard === null && check.ownedVersion === null, "material_card_owner_cleanup");
                check.verify(check.source.qml_equalTo(Settings.Registry.qml_findPrintSetting(check.source.id))
                    && String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "material_card_preserves_source_and_scene");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
