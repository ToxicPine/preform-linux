import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import Consumables 1.0 as Consumables
import UI 1.1 as UI
import NativeMaterialUiFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property MaterialUiFixture fixture: MaterialUiFixture {}
    function verify(ok, code) { if (!ok) throw code; }
    function resolve(machine, code) {
        const profile = resolver.resolve({machine_type_id:machine, required_capabilities:[],
            versioned_material_code:code, layer_thickness_mm:0.1});
        verify(profile && resolver.error === "", "profile_resolution");
        return profile;
    }
    function machineIds(machines) {
        return Array.from(machines).map(machine => resolver.machineIdentifier(machine));
    }
    onTriggered: {
        try {
            fixture.useCLocale();
            const h = UI.MaterialUiHelpers;
            for (const [machine, code, suffix] of [["FORM-4-0","FLGPBK05","V5"],
                                                  ["FORM-3-1","FLGPBK41","V4.1"]]) {
                const profile = resolve(machine, code);
                const provider = profile.qml_reduceToKnobs();
                const scene = provider.material_Scene;
                const label = scene.identifier_materialName + " " + suffix;
                verify(h.qml_getMaterialNameWithVersion(code) === profile.materialNameWithVersion,
                    "code_material_label");
                verify(h.qml_getMaterialNameWithVersion(scene) === label, "scene_material_label");
                verify(h.qml_getMaterialNameWithSettingAndVersion(scene) === label + " ("
                    + scene.identifier_printSettingName + ")", "scene_setting_label");
                verify(h.qml_formatLayerThickness_mm(scene) === "0.100\u00a0mm", "scene_thickness");
                const model = Plugins.Manager.qml_createMachineTypeModel(profile.machineTypeIdAndCapabilities);
                const machineLabel = Plugins.Manager.qml_getMachineTypeMetadata(model).prettyMachineType;
                verify(h.qml_getFullMaterialDescription(scene, Plugins.Manager) === machineLabel + ", "
                    + label + " (" + scene.identifier_printSettingName + "), 0.100\u00a0mm",
                    "full_description");
                verify(h.qml_getDropletIconPath(code) === "qrc:/lib/UI/icons/resin_droplets/"
                    + code.slice(0,6) + ".svg", "recognized_droplet");
            }
            for (const code of ["", "unknown", "λ", "MISMATCH"])
                verify(h.qml_getDropletIconPath(code) === "qrc:/lib/UI/icons/resin_droplets/Unknown.svg",
                    "unknown_droplet");
            verify(h.qml_getMaterialNameWithVersion("MISMATCH") === "Mismatch", "mismatch_label");
            for (const signature of ["qml_getMaterialNameWithVersion(knobs::Material_Scene*)",
                "qml_getMaterialNameWithSettingAndVersion(knobs::Material_Scene*)",
                "qml_formatLayerThickness_mm(knobs::Material_Scene*)",
                "qml_getFullMaterialDescription(knobs::Material_Scene*,PreForm::PreFormPluginManager::PluginManager*)"])
                verify(fixture.nullSceneResult(h, signature) === "", "null_scene_label");
            verify(fixture.nullSceneResult(h,"qml_availableMachineTypesForKnobs(knobs::Material_Scene*)").length === 0,
                "null_scene_machines");
            const profile = resolve("FORM-4-0","FLGPBK05");
            const provider = profile.qml_reduceToKnobs();
            const original = JSON.stringify(provider.getKeyValuePairs());
            const custom = profile.qml_copyAndMakeCustom();
            custom.name = "Fine setting β";
            const fields = custom.publicFields;
            const thickness = fields.find(value => value.categoryKey === "Core_Scene" && value.key === "layer_thickness");
            verify(thickness, "public_thickness_field");
            const value = thickness.value;
            value.booleanValue = false;
            value.doubleValue = 0.1234;
            thickness.value = value;
            custom.qml_setPublicFields(fields);
            const customProvider = custom.qml_reduceToKnobs();
            const scene = customProvider.material_Scene;
            verify(h.qml_getMaterialNameWithVersion(scene) === "Black V5", "custom_material_name");
            verify(h.qml_getMaterialNameWithSettingAndVersion(scene) === "Black V5 (Fine setting β)",
                "custom_setting_name");
            verify(h.qml_getFullMaterialDescription(scene,Plugins.Manager).endsWith(
                ", 0.123\u00a0mm"), "custom_thickness_description");
            verify(h.qml_formatLayerThickness_mm(scene) === "0.123\u00a0mm", "custom_scene_thickness");
            verify(h.qml_getFullMaterialDescription(scene,null) === "", "null_plugin_description");
            const ids = machineIds(h.qml_availableMachineTypesForKnobs(scene));
            verify(ids.length === 2 && ids.every(value => value.machine_type_id === "FORM-4-0")
                && ids.some(value => value.required_capabilities.length === 0)
                && ids.some(value => value.required_capabilities.includes("BiocompatibleMaterials")),
                "regular_and_biocompatible_printers");
            const bioMachine = Array.from(Plugins.Manager.machineTypes).find(value => {
                const id = resolver.machineIdentifier(value);
                return id.machine_type_id === "FORM-4-0"
                    && id.required_capabilities.includes("BiocompatibleMaterials");
            });
            verify(bioMachine, "biocompatible_machine");
            const bioProfile = resolver.availableProfiles(bioMachine).find(value =>
                value.source === 0 && Consumables.ConsumableProperties.isResinBiocompatible(value.versionedMaterialCode));
            verify(bioProfile, "biocompatible_profile");
            const bio = Settings.Registry.qml_findPrintSetting(bioProfile.id);
            const bioProvider = bio.qml_reduceToKnobs();
            const bioModel = Plugins.Manager.qml_createMachineTypeModel(bio.machineTypeIdAndCapabilities);
            const bioLabel = Plugins.Manager.qml_getMachineTypeMetadata(bioModel).prettyMachineType;
            verify(h.qml_getFullMaterialDescription(bioProvider.material_Scene,Plugins.Manager).startsWith(bioLabel + ", "),
                "description_retains_machine_capabilities");
            verify(h.qml_isResinBiocompatible(bio.versionedMaterialCode)
                && !h.qml_isResinBiocompatible("FLGPBK05"), "native_biocompatibility");
            const bioIds = machineIds(h.qml_availableMachineTypesForKnobs(bioProvider.material_Scene));
            verify(bioIds.length === 1 && bioIds[0].machine_type_id === "FORM-4-0"
                && bioIds[0].required_capabilities.includes("BiocompatibleMaterials"), "biocompatible_printer_filter");
            const openFields = custom.publicFields;
            const open = openFields.find(value => value.categoryKey === "Core_Scene" && value.key === "open_material_enabled");
            verify(open, "public_open_material_field");
            open.value = true;
            custom.qml_setPublicFields(openFields);
            const openProvider = custom.qml_reduceToKnobs();
            const openScene = openProvider.material_Scene;
            verify(openScene.identifier_materialCode === "FLOPEN01", "open_material_identity");
            verify(h.qml_getMaterialNameWithVersion(openScene) === openScene.identifier_materialName,
                "open_material_omits_version");
            verify(JSON.stringify(provider.getKeyValuePairs()) === original, "helpers_preserve_source");
            const legacy = resolve("FORM-3-1","FLGPBK41");
            const legacyModel = Plugins.Manager.qml_createMachineTypeModel(legacy.machineTypeIdAndCapabilities);
            const adaptiveProfiles = resolver.availableProfiles(legacyModel);
            const adaptiveEntry = adaptiveProfiles.find(value => value.isAdaptiveThickness);
            verify(adaptiveEntry, "native_adaptive_profile");
            const adaptiveProfile = Settings.Registry.qml_findPrintSetting(adaptiveEntry.id);
            const adaptiveProvider = adaptiveProfile.qml_reduceToKnobs();
            const adaptiveScene = adaptiveProvider.material_Scene;
            verify(adaptiveScene.adaptiveSlice_enabledForMaterial && adaptiveScene.adaptiveSlice_selected,
                "native_adaptive_flags");
            verify(h.qml_getFullMaterialDescription(adaptiveScene,Plugins.Manager).endsWith(", Adaptive"),
                "adaptive_description");
            verify(h.qml_formatLayerThickness_mm(adaptiveScene) ===
                adaptiveScene.identifier_layerThickness_mm.toFixed(3) + "\u00a0mm", "adaptive_scalar_thickness");
            const fixedEntry = adaptiveProfiles.find(value => !value.isAdaptiveThickness
                && value.versionedMaterialCode === adaptiveEntry.versionedMaterialCode);
            verify(fixedEntry, "native_fixed_counterpart");
            const fixedProfile = Settings.Registry.qml_findPrintSetting(fixedEntry.id);
            const fixedProvider = fixedProfile.qml_reduceToKnobs();
            const fixedScene = fixedProvider.material_Scene;
            verify(fixedScene.adaptiveSlice_enabledForMaterial && !fixedScene.adaptiveSlice_selected,
                "native_fixed_flags");
            verify(!h.qml_getFullMaterialDescription(fixedScene,Plugins.Manager).endsWith(", Adaptive"),
                "unselected_adaptive_description");
            verify(fixture.installTranslator(), "translator_install");
            verify(h.qml_getMaterialNameWithVersion("MISMATCH") === "translated:Mismatch",
                "translated_mismatch");
            verify(h.qml_getFullMaterialDescription(adaptiveScene,Plugins.Manager).endsWith(", translated:Adaptive"),
                "translated_adaptive");
            const args = Qt.application.arguments;
            const root = args[args.indexOf("--test-root") + 1];
            verify(fixture.save(h, root + "contract.json"), "contract_write");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"material_ui",
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
