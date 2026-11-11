import QtQml
import QtQml.Models
import LibPreForm.Native 1.0 as Native
import PartCostEstimation 1.0 as Costs
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Costs.JobStatisticsListModel job: Costs.JobStatisticsListModel {
        scene: Native.ProjectInfo.scene
        registry: Costs.Registry
        isEnabled: true
    }
    readonly property Costs.MaterialCostSettingsListModel editor: Costs.MaterialCostSettingsListModel {
        registry: Costs.Registry
    }
    readonly property Instantiator delegates: Instantiator {
        model: check.job
        delegate: QtObject { required property string label; required property string value }
    }
    readonly property Component registryFactory: Component { Native.MaterialCostRegistry {} }
    property var temporaryRegistry
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_statistics",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            rows: job.rowCount(), enabled: job.isEnabled}));
        Qt.exit(1);
    }
    function values() {
        const result = {};
        for (let row = 0; row < job.rowCount(); ++row) {
            const index = job.index(row, 0);
            result[job.data(index, 257)] = {value: job.data(index, 258), info: job.data(index, 259),
                link: job.data(index, 260)};
        }
        return result;
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_fixture");
            const profile = resolver.resolve({machine_type_id: "FS30-1-0", required_capabilities: [],
                versioned_material_code: "FLP12W01", layer_thickness_mm: 0.11});
            verify(profile && commands.changePrintSetting(0, profile), "apply_fuse_profile");
            Qt.callLater(inspect);
        } catch (error) { fail(error); }
    }
    function inspect() {
        try {
            phase = 1;
            verify(job.rowCount() === 18 && delegates.count === 18, "complete_report_rows");
            const labels = ["Material", "Refresh Rate", "Material Cost per kg", "Layer Height",
                "Estimated Total Print Time", "Model Count", "Cage Count", "Total Layers Count",
                "Total Print Height", "Mass Packing Density", "Volumetric Packing Density",
                "Total Powder", "Total Sintered Powder", "Total Unsintered Powder", "Excess Powder",
                "Total Print Cost", "Part Cost", "Excess Powder Cost"];
            for (let row = 0; row < labels.length; ++row) {
                verify(job.data(job.index(row, 0), 257) === labels[row]
                    && delegates.objectAt(row).label === labels[row], "ordered_named_roles");
            }
            let rows = values();
            const scene = Native.ProjectInfo.scene;
            const statistics = Costs.Registry.qml_slsStatistics(scene);
            verify(rows.Material.value === Native.ProjectInfo.activePrintSetting.materialNameWithVersion,
                "native_material_name");
            verify(rows["Layer Height"].value === "0.110 mm" && rows["Model Count"].value === "1"
                && rows["Cage Count"].value === "0", "native_profile_and_counts");
            verify(rows["Estimated Total Print Time"].value === "N/A", "missing_print_time");
            verify(rows["Total Layers Count"].value === String(scene.numLayers)
                && rows["Total Print Height"].value === (scene.visibleModelsHeightFromBuildPlatform_mm / 10).toFixed(3) + " cm",
                "native_layers_and_height");
            verify(rows["Mass Packing Density"].value === (statistics.massPackingDensity * 100).toFixed(2) + "%"
                && rows["Total Powder"].value === (statistics.massOfTotalPowderUse_g / 1000).toFixed(3) + " kg",
                "powder_units_and_format");
            verify(rows["Material Cost per kg"].value === "Enter Info" && rows["Material Cost per kg"].link
                && rows["Total Print Cost"].link && rows["Volumetric Packing Density"].info.length > 0
                && rows["Excess Powder"].info.length > 0 && !rows.Material.link,
                "missing_prices_and_tooltips");
            verify(job.data(job.index(-1, 0), 257) == null && job.data(job.index(0, 0), 0) == null
                && job.rowCount(job.index(0, 0)) === 0, "invalid_indices_and_roles");
            const catalog = Costs.Registry.qml_materials();
            const row = catalog.findIndex(value => value[0] === "FLP12W01");
            verify(row >= 0 && editor.setData(editor.index(row, 0), 80, 258), "stage_price");
            editor.setData(editor.index(row, 0), 30, 259);
            editor.qml_applyAllMaterialCostSettingUpdates();
            phase = 2;
            rows = values();
            const parts = statistics.massOfSinteredPowder_g / 1000;
            const total = statistics.massOfTotalPowderUse_g / 1000;
            const excess = Math.max(0, (30 - parts / total * 100) / 100 * total);
            verify(rows["Refresh Rate"].value === "30.00%" && rows["Material Cost per kg"].value === "80.00"
                && !rows["Material Cost per kg"].link, "applied_inputs");
            verify(rows["Part Cost"].value === (parts * 80).toFixed(2)
                && rows["Excess Powder Cost"].value === (excess * 80).toFixed(2)
                && rows["Total Print Cost"].value === (parts * 80 + excess * 80).toFixed(2)
                && rows["Excess Powder"].value === excess.toFixed(3) + " kg", "native_powder_costs");
            verify(editor.setData(editor.index(row, 0), 0, 259), "stage_zero_refresh");
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(values()["Excess Powder"].value === "0.000 kg"
                && values()["Total Print Cost"].value === (parts * 80).toFixed(2), "excess_clamped_to_zero");
            verify(editor.setData(editor.index(row, 0), 0, 258), "stage_zero_price");
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(values()["Total Print Cost"].value === "0.00" && !values()["Total Print Cost"].link,
                "zero_price_is_present");
            verify(editor.setData(editor.index(row, 0), 80, 258), "restore_price");
            editor.qml_applyAllMaterialCostSettingUpdates();
            job.qml_setPrintTime("2 h – 5 min");
            verify(values()["Estimated Total Print Time"].value === "2 h – 5 min", "print_time_input");
            job.isEnabled = false;
            job.qml_setPrintTime("3 h");
            verify(editor.setData(editor.index(row, 0), 160, 258), "change_disabled_price");
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(values()["Estimated Total Print Time"].value === "2 h – 5 min", "disabled_report_retains_snapshot");
            verify(values()["Material Cost per kg"].value === "80.00", "disabled_prices_retain_snapshot");
            job.isEnabled = true;
            verify(values()["Estimated Total Print Time"].value === "3 h", "reenabled_report_refreshes");
            verify(values()["Material Cost per kg"].value === "160.00", "reenabled_prices_refresh");
            job.qml_setPrintTime("");
            verify(values()["Estimated Total Print Time"].value === "N/A", "clear_print_time");
            job.scene = null;
            verify(job.rowCount() === 0, "cleared_scene_clears_rows");
            job.scene = scene;
            temporaryRegistry = registryFactory.createObject(check);
            job.registry = temporaryRegistry;
            verify(job.rowCount() === 18 && values()["Material Cost per kg"].value === "160.00",
                "replacement_registry_reads_saved_inputs");
            phase = 3;
            temporaryRegistry.destroy();
            temporaryRegistry = null;
            settle.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(job.rowCount() === 0, "sla_has_no_powder_report");
            const emptyProfile = resolver.resolve({machine_type_id: "FS30-1-0", required_capabilities: [],
                versioned_material_code: "FLP12W01", layer_thickness_mm: 0.11});
            verify(emptyProfile && commands.changePrintSetting(0, emptyProfile), "empty_fuse_project");
            verify(job.rowCount() === 18 && values()["Model Count"].value === "0"
                && values()["Total Sintered Powder"].value === "0.000 kg"
                && values()["Excess Powder"].value === "0.000 kg"
                && values()["Total Print Height"].value === "0.000 cm", "empty_fuse_statistics");
            const args = Qt.application.arguments;
            const sourceIndex = args.indexOf("--source-url");
            verify(sourceIndex >= 0 && sourceIndex + 1 < args.length, "missing_fixture");
            task = loader.createTask(args[sourceIndex + 1]);
            verify(task, "create_load_task");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 30
        onTriggered: {
            try {
                verify(job.registry === null && job.rowCount() === 0, "destroyed_registry_clears_rows");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
