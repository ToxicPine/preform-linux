import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.ListModels 1.0 as Models

QtObject {
    id: check
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property var config: ({seamline_supported: false, minimize_seamline: false,
        job_label_supported: false, job_label_enabled: false, bp2_supported: false,
        bp2_optimized: false, timelapse_supported: false, timelapse_enabled: true,
        show_descriptions: true, download_url: ""})
    property var machines: []
    property var state
    property var detached
    property var owner
    property int changes: 0
    property string phase: "initial"
    property string activeData

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_state",
            code: typeof error === "string" ? error : "qml_exception", phase,
            factoryCode: factory.error, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function machine(name) { return machines.find(value => value.name === name).machineType; }
    function identifier(value) { return JSON.stringify(resolver.machineIdentifier(value)); }
    function data(profile) { return JSON.stringify(profile.qml_reduceToKnobs().getKeyValuePairs()); }
    function currentProject() { return data(Native.ProjectInfo.activePrintSetting); }
    function selectedProfileMatches() {
        const profile = state.printSetting;
        verify(state.isConfirmButtonEnabled && profile && profile.qml_supportsMachineTypeModel(state.machineTypeForScene),
            "profile_supports_selected_machine");
        verify(profile.versionedMaterialCode === state.materialCode
            && profile.materialNameWithVersion === state.materialNameWithVersion
            && profile.name === state.printSettingName, "profile_matches_working_material");
        const selected = factory.selectedThickness(state.stepList[2]);
        verify(profile.isAdaptiveThickness ? selected === "ADAPTIVE" : selected === profile.layerThicknessAsDouble,
            "profile_matches_working_thickness");
        const print = state.stepList[3];
        const expected = factory.printerCapabilities(state.machineTypeForScene);
        verify(print.seamlineSettingSupported === expected.seamline_supported
            && print.bp2OptimizationSupported === expected.bp2_supported
            && print.timelapseSupported === (expected.timelapse_supported && !state.printer.isCloudQueue),
            "machine_capabilities_recomputed");
        verify(currentProject() === activeData, "working_changes_preserve_active_project");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeData = currentProject();
            machines = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const seed = factory.printerStep(source, Plugins.Manager.machineTypes, machine(0), null, 0);
            verify(seed && factory.error === "", "native_virtual_printer");
            const initial = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            verify(initial && resolver.error === "", "native_initial_profile");
            const custom = initial.qml_copyAndMakeCustom();
            custom.name = "Working selection λ";
            custom.description = "Retain custom values";
            state = factory.jobSetup(source, seed.selectedPrinter, custom, config, [], false);
            verify(state && factory.error === "" && state.stepList.length === 4, "construct_working_selection");
            verify(state.printSetting.qml_equalTo(custom), "custom_selection_is_copied");
            selectedProfileMatches();
            const steps = state.stepList;
            verify(steps.map(step => step.shortTitle).join("|") === "Printer|Material|Layer Thickness|Print Settings",
                "original_step_order");
            state.selectionsChanged.connect(() => ++changes);
            state.refresh();
            verify(changes === 0 && state.printSetting.qml_equalTo(custom), "refresh_preserves_valid_edits");
            const snapshot = state.printSetting;
            snapshot.name = "Detached mutation";
            verify(state.printSettingName === custom.name && custom.name === "Working selection λ",
                "profile_getter_is_an_independent_snapshot");
            phase = "material";
            const materials = steps[1].materialSelectionModel;
            const alternative = materials.listModels.find(card => !card.isGroupCard && !card.isCustom
                && !card.isOpenMaterialCard && !materials.qml_isCardSelected(card));
            verify(alternative, "native_alternative_material");
            materials.qml_selectMaterial(alternative);
            verify(changes > 0 && state.materialCode !== custom.versionedMaterialCode, "material_selection_propagates");
            selectedProfileMatches();
            phase = "thickness";
            const thickness = steps[2].layerThicknessSelectionModel;
            const otherThickness = thickness.cardList.find(card => !thickness.qml_isCardSelected(card));
            verify(otherThickness, "native_alternative_thickness");
            thickness.qml_selectCard(otherThickness);
            selectedProfileMatches();
            const settled = changes;
            thickness.qml_selectCard(otherThickness);
            state.refresh();
            verify(changes === settled, "unchanged_selection_and_refresh_are_silent");
            phase = "options";
            const print = steps[3];
            print.seamlineSelectionModel.qml_selectCard(print.seamlineSelectionModel.cardList[0]);
            verify(changes > settled && state.seamlineSetting.length > 0, "option_selection_notifies");
            const beforeApply = data(state.printSetting);
            const updated = state.updatedPrintSetting();
            verify(updated && data(state.printSetting) === beforeApply && currentProject() === activeData,
                "updated_profile_preserves_selection_and_project");
            verify(print.timelapseSupported && updated.qml_reduceToKnobs().getKeyValuePairs()
                .Form4_Print.camera_timelapseVideo_enabled === print.timelapseEnabled,
                "updated_profile_applies_timelapse");
            phase = "printer";
            for (const type of [11, 1, 0]) {
                steps[0].qml_selectPrinterType(type);
                verify(identifier(state.machineTypeForScene) === identifier(machine(type)), "printer_type_propagates");
                selectedProfileMatches();
                verify(state.stepList.every((step, index) => step === steps[index]), "step_identity_is_stable");
            }
            phase = "empty";
            verify(factory.configureThickness(steps[2], state.machineTypeForScene, "missing", null, 3),
                "empty_native_thickness_choices");
            verify(!state.isConfirmButtonEnabled && state.printSetting === null
                && steps[3].printSettingSelectionModel.cardList.length === 0, "empty_selection_drops_stale_profiles");
            state.refresh();
            selectedProfileMatches();
            phase = "active_snapshot";
            const fromActive = factory.jobSetup(source, state.printer, null, config, [], false);
            verify(fromActive && factory.error === "", "owning_active_profile_initialization");
            verify(fromActive.printSetting.qml_supportsMachineTypeModel(fromActive.machineTypeForScene),
                "active_profile_repairs_for_working_machine");
            phase = "scene_reset";
            const stableSteps = state.stepList;
            const beforeReset = changes;
            verify(factory.configureJobSetup(state, source, machine(0), null, custom, config, [], false)
                && factory.error === "", "scene_reset_without_incoming_printer");
            verify(state.stepList.every((step, index) => step === stableSteps[index])
                && state.printSetting.qml_equalTo(custom) && changes === beforeReset + 1,
                "scene_reset_preserves_steps_and_emits_once");
            selectedProfileMatches();
            const fromScene = factory.scenePrintSetting(factory.copySceneKnobs(Native.ProjectInfo.activeKnobs.material_Scene));
            const sceneMachine = Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(
                [Native.ProjectInfo.activeKnobs.material_Scene.identifier_machineTypeId])[0];
            verify(fromScene && factory.error === "" && sceneMachine, "independent_source_scene_profile");
            verify(factory.configureJobSetup(state, source, sceneMachine, Native.ProjectInfo.activePrinter,
                fromScene, config, [], false) && factory.error === "", "reconfigure_from_native_source_scene");
            verify(state.stepList.every((step, index) => step === stableSteps[index])
                && currentProject() === activeData, "source_scene_reset_preserves_identity_and_project");
            selectedProfileMatches();
            phase = "lifetime";
            owner = factoryComponent.createObject(check);
            const owned = owner.jobSetup(source, state.printer, state.printSetting, config, [], false);
            verify(owned && owner.error === "", "owned_working_selection");
            detached = owned.printSetting;
            owner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 100
        onTriggered: {
            try {
                verify(owner === null && detached && detached.name.length > 0, "snapshot_survives_owner");
                verify(currentProject() === activeData, "destruction_preserves_active_project");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: fail("timeout") }
}
