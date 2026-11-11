import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job

Window {
    id: check
    width: 650
    height: 400
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property Job.MaterialSelectionModel selection
    property var sources: []
    property string activeId: ""
    Rectangle { id: capture; anchors.fill: parent; color: "white" }
    Loader {
        id: grid
        anchors.fill: parent
        anchors.margins: 20
        active: check.selection !== null
        sourceComponent: Job.MaterialSelectionItem {
            materialSelectionModel: check.selection
            materialCategoryFilters: ["General Purpose"]
            printerMaterialButtonUrl: ""
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_assets",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function images(item) {
        let found = item.source !== undefined && item.status !== undefined && item.fillMode !== undefined ? [item] : [];
        for (const child of item.children || []) found = found.concat(images(child));
        return found;
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const data = factory.materialAssets(["FLGPBK", "FLGPCL", "FLRG10", "FLDBLP", "UNKNOWN"], ["Denture Base", "Unknown group"], false);
            verify(factory.error === "" && data.orderedCategories.join(",") === "4,3,5,6,8,2,7,9", "native_category_order");
            const black = data.materials.FLGPBK;
            const clear = data.materials.FLGPCL;
            verify(black.description === "Fine detail, matte black finish" && black.categories.join(",") === "2"
                && clear.description === "Transparent, polishes to near optical clarity", "native_rich_copy_and_membership");
            verify(data.materials.FLRG10.categories.join(",") === "3"
                && data.materials.FLDBLP.categories.join(",") === "4", "native_engineering_and_dental_categories");
            verify(clear.iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/Materials/Standard/FLGPCL.jpg"
                && clear.learnMoreUrl.toString() === "https://formlabs.com/store/materials/clear-resin", "native_image_and_store_url_resolution");
            verify(data.groups["Denture Base"].description === "Direct printed dental prosthetics"
                && data.groups["Denture Base"].categories.join(",") === "4"
                && data.groups["Denture Base"].iconUrl.toString() === "qrc:/lib/UI/icons/JobSetup/Materials/Standard/FLDB.jpg",
                "native_group_assets_and_categories");
            verify(data.materials.UNKNOWN.categories.join(",") === "9" && data.materials.UNKNOWN.description === undefined
                && data.materials.UNKNOWN.iconUrl === undefined && data.groups["Unknown group"].description === undefined,
                "native_unknown_assets_preserve_optional_absence");
            const dental = factory.materialAssets(["FLDBLP"], [], true);
            verify(dental.materials.FLDBLP.learnMoreUrl.toString() === "https://dental.formlabs.com/store/materials/denture-base-resin-1l",
                "native_dental_store_root");
            black.description = "Changed local copy";
            verify(factory.materialAssets(["FLGPBK"], [], false).materials.FLGPBK.description === "Fine detail, matte black finish",
                "native_asset_snapshot_isolation");
            const empty = factory.materialAssets([], [], false);
            verify(Object.keys(empty.materials).length === 0 && Object.keys(empty.groups).length === 0
                && empty.orderedCategories.length === 8, "empty_asset_queries_keep_native_order");
            const cards = [];
            for (const [baseCode, code] of [["FLGPBK", "FLGPBK05"], ["FLGPCL", "FLGPCL05"]]) {
                const profile = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                    versioned_material_code: code, layer_thickness_mm: 0.1});
                verify(profile, "native_asset_profile_source");
                sources.push(profile);
                const asset = factory.materialAssets([baseCode], [], false).materials[baseCode];
                const card = factory.materialCard([profile], {title: profile.materialName, description: asset.description,
                    iconUrl: asset.iconUrl, learnMoreUrl: asset.learnMoreUrl, isCustom: false}, code);
                verify(card && card.description === asset.description && card.iconUrl.toString() === asset.iconUrl.toString(),
                    "native_assets_reach_original_card_contract");
                cards.push(card);
            }
            // Category translation and machine eligibility policy remain the
            // owning step's responsibility; these explicit cards test assets.
            selection = factory.materialSelection([{categoryName: "General Purpose", cardModels: cards}], "FLGPBK05");
            verify(selection, "native_asset_selection");
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 300
        onTriggered: {
            try {
                check.verify(grid.status === Loader.Ready, "original_material_grid_load");
                const loaded = check.images(grid.item).filter(item => item.source.toString().includes("/JobSetup/Materials/Standard/"));
                check.verify(loaded.length === 2 && loaded.every(item => item.status === Image.Ready), "original_native_material_photos_load");
                for (const source of check.sources)
                    check.verify(source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "assets_preserve_registry");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId, "assets_preserve_active_scene");
                const args = Qt.application.arguments;
                const output = args.indexOf("--screenshot");
                if (output >= 0) {
                    check.verify(output + 1 < args.length, "missing_screenshot_path");
                    check.verify(check.contentItem.grabToImage(result => {
                        try { check.verify(result.saveToFile(args[output + 1]), "screenshot_save"); Qt.exit(0); }
                        catch (error) { check.fail(error); }
                    }), "screenshot_capture");
                } else Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
