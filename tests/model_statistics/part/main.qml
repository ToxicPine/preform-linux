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
    readonly property Costs.ModelStatisticsListModel report: Costs.ModelStatisticsListModel {
        scene: Native.ProjectInfo.scene
        registry: Costs.Registry
        isEnabled: true
    }
    readonly property Costs.MaterialCostSettingsListModel editor: Costs.MaterialCostSettingsListModel {
        registry: Costs.Registry
    }
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Instantiator delegates: Instantiator {
        model: check.report
        delegate: QtObject {
            required property string modelName
            required property string modelPowder
            required property int depth
        }
    }
    property var task
    property int phase: 0
    property int expansions: 0
    property int completions: 0
    readonly property Connections notifications: Connections {
        target: check.report
        function onExpansionChanged() { ++check.expansions; }
        function onBackgroundProcessingCompleted() { ++check.completions; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_statistics",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            rows: report.rowCount()}));
        Qt.exit(1);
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
            const scene = Native.ProjectInfo.scene;
            verify(report.rowCount() === scene.modelCount && delegates.count === report.rowCount(),
                "native_item_count");
            const index = report.index(0, 0);
            const id = report.data(index, 258);
            verify(scene.modelIds.map(String).indexOf(String(id)) >= 0, "native_item_identity");
            const statistics = Costs.Registry.qml_slsStatistics(scenes.copyWithModelsSelected(scene, [id]));
            const mass = statistics.massOfSelectedModels_g / 1000;
            verify(report.data(index, 266) === mass.toFixed(3) && mass > 0, "native_item_mass_kg");
            verify(report.data(index, 265).length > 0 && report.data(index, 265) === delegates.objectAt(0).modelName
                && delegates.objectAt(0).modelPowder === mass.toFixed(3) && delegates.objectAt(0).depth === 0,
                "named_native_roles");
            verify(report.data(index, 259) === 0 && report.data(index, 260) === false
                && report.data(index, 261) === false && report.data(index, 262) === 0
                && report.data(index, 263) == null, "leaf_hierarchy_roles");
            verify(report.data(index, 267) == null, "missing_price_is_not_zero");
            verify(report.data(report.index(-1, 0), 265) == null && report.data(index, 257) == null
                && report.rowCount(index) === 0, "invalid_indices_and_roles");
            phase = 2;
            report.qml_expandElement(id);
            verify(expansions === 1 && report.data(report.index(0, 0), 261), "expansion_metadata");
            report.qml_expandElement(id);
            verify(expansions === 1, "duplicate_expansion_silent");
            report.qml_collapseElement(id);
            verify(expansions === 2 && !report.data(report.index(0, 0), 261), "collapse_metadata");
            report.qml_collapseElement(id);
            verify(expansions === 2, "duplicate_collapse_silent");
            const row = Costs.Registry.qml_materials().findIndex(value => value[0] === "FLP12W01");
            verify(row >= 0 && editor.setData(editor.index(row, 0), 80, 258), "stage_price");
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(report.data(report.index(0, 0), 267) === (mass * 80).toFixed(2), "part_only_cost");
            editor.setData(editor.index(row, 0), 0, 258);
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(report.data(report.index(0, 0), 267) === "0.00", "explicit_zero_price");
            phase = 3;
            report.isEnabled = false;
            editor.setData(editor.index(row, 0), 160, 258);
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(report.data(report.index(0, 0), 267) === "0.00", "disabled_snapshot_retained");
            report.isEnabled = true;
            verify(report.data(report.index(0, 0), 267) === (mass * 160).toFixed(2), "reenabled_latest_price");
            report.scene = null;
            verify(report.rowCount() === 0, "cleared_scene_clears_rows");
            report.scene = scene;
            verify(report.rowCount() === 1, "scene_restore");
            report.registry = null;
            verify(report.rowCount() === 0 && completions > 0, "cleared_registry_clears_rows");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            verify(report.rowCount() === 0, "sla_has_no_powder_report");
            const profile = resolver.resolve({machine_type_id: "FS30-1-0", required_capabilities: [],
                versioned_material_code: "FLP12W01", layer_thickness_mm: 0.11});
            verify(profile && commands.changePrintSetting(0, profile) && report.rowCount() === 0,
                "empty_fuse_report");
            const args = Qt.application.arguments;
            const source = args.indexOf("--source-url");
            verify(source >= 0 && source + 1 < args.length, "missing_fixture");
            task = loader.createTask(args[source + 1]);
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
