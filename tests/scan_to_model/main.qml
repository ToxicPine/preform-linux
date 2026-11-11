import QtQuick
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import ModelEditUtils 1.0 as Edit
import Task 1.0 as Task
import NativeScanToModelFixture 1.0

Item {
    id: check
    readonly property ScanToModelFixture fixture: ScanToModelFixture {}
    readonly property Edit.ScanToModelParams params: Edit.ScanToModelParams {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    property var task
    property var sourceScene
    property var futureScene
    property var futureParams
    property real sourceHeight
    property int changes: 0
    property int trimChanges: 0
    property int extrusionChanges: 0
    property int hollowChanges: 0
    property int phase: 0
    property var observed: ({})
    function argument(name) { const a = Qt.application.arguments; return a[a.indexOf(name) + 1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "scan_to_model",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0, observed: observed}));
        Qt.exit(1);
    }
    function parameters() {
        const registry = Lib.ScanToModelRegistry;
        verify(fixture.save(params, argument("--test-root") + "params.json")
            && fixture.save(registry, argument("--test-root") + "registry.json"), "metadata");
        registry.extrudeLength_mmChanged.connect(function() { ++changes; });
        if (argument("--phase") === "restore") {
            verify(registry.extrudeLength_mm === 6.25 && registry.getExtrudeLength_mm() === 6.25,
                "distance_restored");
            Qt.exit(0);
            return;
        }
        verify(registry.extrudeLength_mm === 0 && registry.getExtrudeLength_mm() === 0,
            "distance_default");
        registry.setExtrudeDistance_mm(4);
        registry.extrudeLength_mm = 4 + 1e-13;
        verify(changes === 1 && registry.getExtrudeLength_mm() === 4, "distance_fuzzy_notify");
        registry.extrudeLength_mm = 0;
        registry.setExtrudeDistance_mm(1e-15);
        verify(changes === 3 && registry.extrudeLength_mm === 1e-15, "distance_zero_comparison");
        registry.setExtrudeDistance_mm(6.25);
        verify(changes === 4 && registry.extrudeLength_mm === 6.25, "distance_property_notify");
        verify(params.trimHeight_mm === 0 && params.extrudeLength_mm === 0 && !params.hollow,
            "native_parameter_defaults");
        params.trimHeightChanged.connect(function() { ++trimChanges; });
        params.extrudeLengthChanged.connect(function() { ++extrusionChanges; });
        params.hollowChanged.connect(function() { ++hollowChanges; });
        params.trimHeight_mm = 25;
        params.extrudeLength_mm = registry.getExtrudeLength_mm();
        params.hollow = true;
        verify(trimChanges === 1 && extrusionChanges === 1 && hollowChanges === 1, "native_parameter_notifications");
        params.hollow = false;
        const future = Edit.ModelEditUtilsTaskFactory.makeFutureScanToModelParams();
        verify(future && !future.isFinished && future.data === null, "native_parameter_future");
        phase = 1;
        task = loader.createTask(argument("--source-url"));
        task.returning.connect(function(status) {
            try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); cut(); }
            catch (error) { fail(error); }
        });
        task.start();
    }
    function cut() {
        phase = 2;
        const original = Native.ProjectInfo.scene;
        const originalCount = original.modelCount;
        sourceScene = scenes.copyWithModelsSelected(original, [original.modelIds[0]]);
        sourceHeight = sourceScene.visibleSelectedModelsHeightFromBuildPlatform_mm;
        params.trimHeight_mm = sourceHeight / 2;
        observed = {selected: sourceScene.visibleSelectedModelCount, height: sourceHeight,
            trim: params.trimHeight_mm, models: originalCount};
        verify(sourceScene.visibleSelectedModelCount === 1 && sourceHeight > params.trimHeight_mm,
            "selected_input");
        futureScene = scenes.makeFutureScene();
        task = Edit.ModelEditUtilsTaskFactory.qml_cutAndExtrudeSelectedModelToBuildPlatform(sourceScene, futureScene, params);
        verify(task !== null, "native_cut_task");
        task.returning.connect(function(status) {
            try {
                verify(status === Task.I_Task.Succeeded && futureScene.isFinished && futureScene.data,
                    "native_cut_result");
                verify(sourceScene.visibleSelectedModelsHeightFromBuildPlatform_mm === sourceHeight,
                    "source_immutable");
                verify(futureScene.data.modelCount === originalCount
                    && futureScene.data.visibleSelectedModelsHeightFromBuildPlatform_mm > 0,
                    "result_geometry");
                const resultHeight = futureScene.data.visibleSelectedModelsHeightFromBuildPlatform_mm;
                const expectedHeight = sourceHeight - params.trimHeight_mm + params.extrudeLength_mm;
                observed = {sourceHeight: sourceHeight, resultHeight: resultHeight, expectedHeight: expectedHeight};
                verify(Math.abs(resultHeight - expectedHeight) < 0.01, "trimmed_and_extruded_height");
                const result = scenes.makeCopy(futureScene.data);
                Lib.AppState.commands.pushToActiveBuildVolume(result, "Scan fixture");
                verify(Native.CommandHistory.canUndo && Native.ProjectInfo.scene.modelCount === originalCount,
                    "apply_native_history");
                Native.CommandHistory.undo();
                Native.CommandHistory.redo();
                verify(Native.ProjectInfo.scene.modelCount === originalCount, "redo");
                orient();
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function orient() {
        phase = 3;
        futureScene = scenes.makeFutureScene();
        futureParams = Edit.ModelEditUtilsTaskFactory.makeFutureScanToModelParams();
        task = Edit.ModelEditUtilsTaskFactory.qml_makeDentalOrientationTask(sourceScene, futureScene, 15, params, futureParams);
        verify(task !== null && !futureParams.isFinished, "native_orientation_task");
        task.returning.connect(function(status) {
            try {
                verify(status === Task.I_Task.Succeeded && futureScene.isFinished && futureScene.data
                    && futureParams.isFinished && futureParams.data, "native_orientation_result");
                const copy = futureParams.getDataCopy();
                const returned = futureParams.data;
                verify(copy && copy !== returned && copy.trimHeight_mm === returned.trimHeight_mm
                    && copy.extrudeLength_mm === returned.extrudeLength_mm && copy.hollow === returned.hollow,
                    "parameter_copy");
                const previous = returned.trimHeight_mm;
                copy.trimHeight_mm = previous + 1;
                verify(returned.trimHeight_mm === previous, "independent_parameter_copy");
                verifyOriginal();
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function verifyOriginal() {
        phase = 4;
        const component = Qt.createComponent("qrc:/lib/SLA/UI/ScanToModel/ScanToModelStateMachine.qml", Component.PreferSynchronous);
        verify(component.status === Component.Ready, "original_scan_workflow_compiles");
        Qt.exit(0);
    }
    Component.onCompleted: {
        try { parameters(); } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 120000; running: true; onTriggered: check.fail("deadline")
    }
}
