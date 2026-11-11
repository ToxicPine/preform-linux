import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.MaterialCostRegistry materials: Native.MaterialCostRegistry {}
    readonly property Native.SLSMaterialUsageCalculator usage: Native.SLSMaterialUsageCalculator {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function near(actual, expected, code) {
        verify(Number.isFinite(actual) && Math.abs(actual - expected) <= Math.max(1, Math.abs(expected)) * 1e-9, code);
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "sls_material_usage",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_fixture");
            verify(Object.keys(materials.qml_slsStatistics(Native.ProjectInfo.scene)).length === 0,
                "sla_has_no_powder_report");
            phase = 1;
            const profile = resolver.resolve({machine_type_id: "FS30-1-0", required_capabilities: [],
                versioned_material_code: "FLP12W01", layer_thickness_mm: 0.11});
            verify(profile && profile.versionedMaterialCode === "FLP12W01", "resolve_fuse_profile");
            verify(commands.changePrintSetting(0, profile), "apply_fuse_profile");
            const scene = Native.ProjectInfo.scene;
            const metadata = Plugins.Manager.qml_getMachineTypeMetadataWithMachineTypeId(scene.machineTypeIdString);
            verify(metadata.isSLSOrUnknown && !metadata.isSLAOrUnknown && scene.visibleModelCount > 0,
                "native_fuse_scene");
            const knobs = profile.qml_reduceToKnobs();
            const fused = knobs.material_Pilkington_Print.powder_density_fused_gpcm3;
            const unfused = knobs.material_Pilkington_Print.powder_density_unfused_gpcm3;
            verify(Number.isFinite(fused) && Number.isFinite(unfused) && fused > unfused && unfused > 0,
                "native_powder_densities");
            usage.scene = scene;
            usage.powderDensityFused_gpcm3 = fused;
            usage.powderDensityUnfused_gpcm3 = unfused;
            phase = 2;
            const mass = usage.massOfTotalPowderUse_g;
            const volume = usage.volumeOfTotalPowderUse_mL;
            const part = usage.massOfSinteredPowder_g;
            const statistics = materials.qml_slsStatistics(scene);
            near(statistics.powderDensityFused_gpcm3, fused, "scene_fused_density");
            near(statistics.powderDensityUnfused_gpcm3, unfused, "scene_unfused_density");
            near(statistics.massOfTotalPowderUse_g, mass, "automatic_native_total_mass");
            near(statistics.volumeOfTotalPowderUse_mL, volume, "automatic_native_total_volume");
            near(statistics.massOfSinteredPowder_g, part, "automatic_native_part_mass");
            const process = statistics.preprintPowder_g + statistics.postprintPowder_g;
            verify(Number.isFinite(process) && process >= 0 && process < mass,
                "native_process_powder");
            verify(Number.isFinite(mass) && mass > part && part > 0 && volume > 0,
                "native_nonempty_powder_statistics");
            near(mass, part + usage.massOfTotalUnsinteredPowder_g, "powder_mass_conservation");
            near(usage.massPackingDensity, part / mass, "mass_packing_density");
            verify(usage.volumetricPackingDensity > 0 && usage.volumetricPackingDensity <= 1,
                "volume_packing_density");
            verify(usage.massOfSelectedModels_g >= 0 && usage.massOfSelectedModels_g <= part,
                "selected_model_mass");
            const originalSelection = JSON.stringify(scene.selectedModelIds);
            const selected = scenes.copyWithModelsSelected(scene, scene.visibleModelIds);
            const deselected = scenes.copyWithModelsSelected(scene, []);
            verify(selected && deselected && JSON.stringify(scene.selectedModelIds) === originalSelection,
                "selection_snapshot_isolation");
            const selectedStatistics = materials.qml_slsStatistics(selected);
            const deselectedStatistics = materials.qml_slsStatistics(deselected);
            near(selectedStatistics.massOfSelectedModels_g, part, "all_selected_mass");
            near(deselectedStatistics.massOfSelectedModels_g, 0, "deselected_mass");
            near(selectedStatistics.massOfTotalPowderUse_g, mass, "selection_preserves_total_mass");
            near(deselectedStatistics.massOfTotalPowderUse_g, mass, "deselection_preserves_total_mass");
            usage.powderDensityFused_gpcm3 = fused * 2;
            usage.powderDensityUnfused_gpcm3 = unfused * 2;
            near(usage.massOfTotalPowderUse_g, (mass - process) * 2 + process,
                "density_preserves_process_mass");
            near(usage.volumeOfTotalPowderUse_mL, volume - process / unfused / 2,
                "density_scales_process_volume");
            near(usage.massOfSinteredPowder_g, part * 2, "density_scales_part_mass");
            phase = 3;
            usage.scene = null;
            near(usage.massOfTotalPowderUse_g, 0, "cleared_scene_mass");
            near(usage.volumeOfTotalPowderUse_mL, 0, "cleared_scene_volume");
            near(statistics.massOfTotalPowderUse_g, mass, "independent_statistics_snapshot");
            verify(Object.keys(materials.qml_slsStatistics(null)).length === 0
                && Object.keys(materials.qml_slsStatistics(check)).length === 0,
                "invalid_scene_has_no_powder_report");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            const args = Qt.application.arguments;
            const index = args.indexOf("--source-url");
            verify(index >= 0 && index + 1 < args.length, "missing_fixture");
            task = loader.createTask(args[index + 1]);
            verify(task, "create_load_task");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
