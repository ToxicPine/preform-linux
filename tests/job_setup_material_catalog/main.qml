import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string machineId: ""
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_catalog",
            code: typeof error === "string" ? error : "qml_exception", machine: machineId, factoryCode: factory.error,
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
    onTriggered: {
        try {
            const before = String(Native.ProjectInfo.activePrintSetting.id);
            for (const entry of [
                {id: "FORM-4-0", code: "FLGPBK05", name: "Black"},
                {id: "FORM-3-1", code: "FLGPWH41", name: "White"},
                {id: "FS30-1-0", code: "FLP12G01", name: "Nylon 12"},
                {id: "FRMB-3-0", code: "FLDBLP01", name: "Denture Base"}
            ]) {
                machineId = entry.id;
                const model = machine(entry.id);
                const catalog = factory.materialCatalog(model, false, entry.code);
                verify(catalog && factory.error === "", "production_catalog_assembled");
                verify(factory.selectedMaterialCode(catalog) === entry.code, "incoming_native_version_preserved");
                const cards = catalog.listModels;
                verify(cards.length > 0 && catalog.categoryModels.length > 0, "nonempty_production_categories");
                const selected = cards.filter(card => card.title === entry.name);
                verify(selected.length > 0 && selected.every(card => card.isGroupCard
                    ? catalog.qml_isGroupCardSelected(card) : catalog.qml_isCardSelected(card)), "incoming_card_highlight");
                const order = ["Dental", "Engineering", "Casting", "Medical", "Powder", "General Purpose", "Form X", "Other"];
                const categoryOrder = catalog.categoryModels.map(category => order.indexOf(category.categoryName));
                verify(categoryOrder.every((value, index) => value >= 0 && (index === 0 || categoryOrder[index - 1] < value)),
                    "native_category_order_and_empty_elision");
                for (const category of catalog.categoryModels) {
                    verify(category.cardModels.length > 0, "no_empty_category");
                    const titles = category.cardModels.map(card => card.title);
                    verify(new Set(titles).size === titles.length, "unique_material_families_per_category");
                    for (const card of category.cardModels) {
                        verify(card.versionModels.length > 0 && card.versionSelectionIndex >= 0
                            && card.versionSelectionIndex < card.versionModels.length, "usable_native_version_selection");
                        verify(card.iconUrl.toString().startsWith("qrc:/lib/UI/icons/JobSetup/Materials/"), "upstream_material_image");
                    }
                }
                if (entry.id === "FORM-4-0") {
                    const black = selected[0];
                    verify(!black.isGroupCard && !black.isCustom && black.description === "Fine detail, matte black finish"
                        && black.iconUrl.toString().endsWith("/Standard/FLGPBK.jpg"), "native_material_presentation");
                    const defaults = factory.materialCatalog(model, false, "");
                    verify(defaults && factory.selectedMaterialCode(defaults)
                        === factory.defaultMaterialProfile(model).versionedMaterialCode, "sdk_recommended_material_default");
                    const repeated = factory.materialCatalog(model, false, entry.code);
                    verify(repeated && JSON.stringify(repeated.categoryModels.map(category => category.cardModels.map(card => card.title)))
                        === JSON.stringify(catalog.categoryModels.map(category => category.cardModels.map(card => card.title))),
                        "stable_material_catalog_order");
                }
                if (entry.id === "FORM-3-1") {
                    const draft = cards.filter(card => card.title === "Draft");
                    verify(draft.length > 0 && draft.every(card => card.versionModels.map(version => version.versionString).join(",") === "V1,V2"),
                        "native_named_family_spans_base_codes");
                    const card = draft[0];
                    catalog.qml_selectVersion(card, card.versionModels[0]);
                    verify(factory.selectedMaterialCode(catalog) === "FLDRBL01", "draft_blue_version_identity");
                    catalog.qml_selectVersion(card, card.versionModels[1]);
                    verify(factory.selectedMaterialCode(catalog) === "FLDRGR02", "draft_grey_version_identity");
                }
                if (entry.id === "FRMB-3-0") {
                    const group = selected[0];
                    verify(group.isGroupCard && group.description === "Direct printed dental prosthetics"
                        && group.iconUrl.toString().endsWith("/Standard/FLDB.jpg"), "native_group_presentation");
                    const shades = group.groupedMaterialModels;
                    verify(shades.length > 1 && shades.some(shade => shade.materialShade === "LP")
                        && shades.every(shade => !shade.materialShade.includes(" ") && shade.dropletUrl.toString().length > 0),
                        "native_shade_labels_and_droplet_assets");
                }
            }
            verify(String(Native.ProjectInfo.activePrintSetting.id) === before, "catalog_queries_preserve_active_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
