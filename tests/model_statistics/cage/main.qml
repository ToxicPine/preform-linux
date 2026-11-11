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
    readonly property Costs.ModelStatisticsListModel report: Costs.ModelStatisticsListModel {
        scene: Native.ProjectInfo.scene
        registry: Costs.Registry
        isEnabled: true
    }
    readonly property Costs.JobStatisticsListModel job: Costs.JobStatisticsListModel {
        scene: Native.ProjectInfo.scene
        registry: Costs.Registry
        isEnabled: true
    }
    readonly property Costs.MaterialCostSettingsListModel editor: Costs.MaterialCostSettingsListModel {
        registry: Costs.Registry
    }
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_statistics_cage",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            rows: report.rowCount()}));
        Qt.exit(1);
    }
    function data(row, role) { return report.data(report.index(row, 0), role); }
    function inspect() {
        try {
            phase = 1;
            verify(report.rowCount() === 3, "group_geometry_and_part_rows");
            verify(data(0, 265) === "Cage λ" && data(1, 265) === "Group Geometry"
                && data(2, 265) === "Part λ", "native_unicode_names_and_order");
            verify(data(0, 259) === 0 && data(1, 259) === 1 && data(2, 259) === 1,
                "group_and_geometry_depth");
            verify(data(0, 260) === true && data(0, 262) === 1 && data(1, 260) === false
                && data(2, 260) === false && data(2, 262) === 0, "native_child_counts");
            verify(String(data(1, 258)) === String(data(0, 258))
                && String(data(0, 258)) !== String(data(2, 258)), "geometry_and_model_identity");
            const scene = Native.ProjectInfo.scene;
            const statistics = Costs.Registry.qml_slsStatistics(scene);
            const total = statistics.massOfSinteredPowder_g / 1000;
            const selected = Costs.Registry.qml_slsStatistics(scenes.copyWithModelsSelected(scene, [data(2, 258)]));
            const part = selected.massOfSelectedModels_g / 1000;
            verify(total > part && part > 0, "native_cage_mass");
            verify(data(0, 266) === total.toFixed(3) && data(1, 266) === (total - part).toFixed(3)
                && data(2, 266) === part.toFixed(3), "conserved_group_and_geometry_mass");
            verify(job.rowCount() === 18 && job.data(job.index(5, 0), 258) === "1"
                && job.data(job.index(6, 0), 258) === "1", "native_job_part_and_cage_counts");
            phase = 2;
            const row = Costs.Registry.qml_materials().findIndex(value => value[0] === "FLP12W01");
            verify(row >= 0 && editor.setData(editor.index(row, 0), 123456, 258), "stage_sensitive_price");
            editor.qml_applyAllMaterialCostSettingUpdates();
            verify(data(0, 267) === (total * 123456).toFixed(2)
                && data(1, 267) === ((total - part) * 123456).toFixed(2)
                && data(2, 267) === (part * 123456).toFixed(2), "precise_subtree_costs");
            report.qml_expandElement(data(0, 258));
            verify(report.rowCount() === 3 && data(0, 261) === true && data(1, 261) === false,
                "expanded_report_keeps_descendants");
            report.qml_collapseElement(data(0, 258));
            verify(report.rowCount() === 3 && data(0, 261) === false, "collapsed_report_keeps_descendants");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_cage_fixture");
            Qt.callLater(inspect);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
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
