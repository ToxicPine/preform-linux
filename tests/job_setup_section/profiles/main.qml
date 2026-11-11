import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_section_profiles",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const machine = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes)
                .find(type => type.name === 0).machineType;
            const identifier = {machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1};
            const original = resolver.resolve(identifier);
            verify(original && resolver.error === "", "native_source_profile");
            const custom = original.qml_copyAndMakeCustom();
            custom.name = "Section fixture";
            custom.description = "Custom description λ";
            const material = factory.materialStep(machine, "FLGPBK05", false, [], 1);
            const print = factory.printSettings(identifier, custom,
                {seamline_supported: false, minimize_seamline: false, job_label_supported: false,
                 job_label_enabled: false, bp2_supported: false, bp2_optimized: false,
                 timelapse_supported: false, timelapse_enabled: false, show_descriptions: true, download_url: ""}, 2);
            verify(material && print && factory.error === "", "native_profile_steps");
            const section = factory.section("Global Settings", [material, print]);
            verify(section && section.summaryText === original.materialNameWithVersion + ", " + custom.description,
                "native_material_version_and_profile_description");
            let changes = 0;
            section.selectionsChanged.connect(() => ++changes);
            const settings = print.printSettingSelectionModel;
            verify(settings.cardList.length > 0, "native_print_setting_card");
            settings.qml_selectCard(settings.cardList[0]);
            verify(changes === 1 && section.summaryText === original.materialNameWithVersion + ", " + original.description,
                "stock_profile_selection_updates_summary");
            settings.qml_selectCard(settings.cardList[0]);
            verify(changes === 1, "repeat_profile_selection_is_silent");
            const choices = material.materialSelectionModel;
            const alternative = choices.listModels.find(card => !card.isGroupCard && !card.isCustom
                && !card.isOpenMaterialCard && !choices.qml_isCardSelected(card));
            verify(alternative, "native_material_alternative");
            choices.qml_selectMaterial(alternative);
            const code = factory.selectedMaterialCode(material);
            const selected = resolver.availableProfiles(machine).find(profile => profile.versionedMaterialCode === code);
            verify(selected && changes === 2
                && section.summaryText === selected.materialNameWithVersion + ", " + original.description,
                "native_material_selection_updates_full_version_name");
            choices.qml_selectMaterial(alternative);
            verify(changes === 2, "repeat_material_selection_is_silent");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "section_changes_preserve_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
