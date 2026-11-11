import QtQuick
import QtQuick.Window
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import PartCostEstimation 1.0 as Costs
import Task 1.0 as Task

Window {
    id: check
    width: 1000
    height: 900
    visible: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Lib.PrintTimeTracker tracker: Lib.PrintTimeTracker {}
    property var task
    property int phase: 0
    Costs.PrintReportView {
        id: report
        anchors.fill: parent
        scene: Native.ProjectInfo.scene
        printTimeTracker: check.tracker
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "model_statistics_view",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function texts(item, result) {
        if (item.visible && item.opacity > 0 && typeof item.text === "string") result.push(item.text);
        for (let i = 0; i < item.children.length; ++i) texts(item.children[i], result);
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_cage_fixture");
            settle.start();
        } catch (error) { fail(error); }
    }
    Component.onCompleted: {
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
    Timer {
        id: settle
        interval: 250
        onTriggered: {
            try {
                check.phase = 1;
                check.verify(report.modelsStatsModel.rowCount() === 3
                    && report.jobStatsModel.rowCount() === 18, "upstream_report_models");
                const values = [];
                check.texts(report, values);
                for (const value of ["Cage λ", "Group Geometry", "Part λ", "Enter Info", "Report",
                    "Model Level Statistics", "Print Level Statistics"])
                    check.verify(values.indexOf(value) >= 0, "upstream_visible_report_text");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
