import QtQuick
import LibPreForm.Native 1.0 as Native
import AutoOrient 1.0 as AutoOrient
import Task 1.0 as Task
import NativeAutoOrientFixture 1.0

Item {
    id: check
    readonly property AutoOrientFixture fixture: AutoOrientFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property var task
    property var future
    property var supportKnobs
    property int phase: 0
    property real sourceHeight
    function argument(name) { const a = Qt.application.arguments; return a[a.indexOf(name) + 1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "auto_orient", phase: phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function rotation(value) { return [value.scalar, value.x, value.y, value.z]; }
    function orient() {
        phase = 1;
        const scene = Native.ProjectInfo.scene;
        const model = scene.qml_modelIdToModel(scene.modelIds[0]);
        sourceHeight = scene.visibleModelsHeightFromBuildPlatform_mm;
        supportKnobs = resolver.supportKnobs(Native.ProjectInfo.activePrintSetting);
        verify(model && supportKnobs && resolver.error.length === 0, "native_profile_inputs");
        future = AutoOrient.AutoOrientTaskFactory.qml_makeFutureAutoOrientResult();
        verify(future && !future.isFinished && future.data === null, "empty_future");
        const prefix = argument("--test-root");
        verify(fixture.save(AutoOrient.AutoOrientTaskFactory, prefix + "factory.json")
            && fixture.save(future, prefix + "future.json"), "factory_metadata");
        task = AutoOrient.AutoOrientTaskFactory.qml_makeMeshBasedAutoOrientTask(
            model, scene, Native.ProjectInfo.activeKnobs.autoOrient, supportKnobs, future, 0);
        verify(task !== null, "native_task");
        task.returning.connect(function(status) {
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished
                    && future.data && future.data.isValid, "native_orientation_result");
                const original = rotation(future.data.rotation_world_from_model);
                const norm = original.reduce((sum, component) => sum + component * component, 0);
                verify(original.every(Number.isFinite) && Math.abs(norm - 1) < 0.0001,
                    "valid_result_rotation");
                const copy = future.getDataCopy();
                verify(copy && copy !== future.data && copy.isValid
                    && JSON.stringify(rotation(copy.rotation_world_from_model)) === JSON.stringify(original),
                    "independent_result_copy");
                verify(scene.visibleModelsHeightFromBuildPlatform_mm === sourceHeight,
                    "source_immutable");
                verify(fixture.save(future.data, prefix + "result.json"), "result_metadata");
                const component = Qt.createComponent("qrc:/lib/SLA/UI/qml/SLAAutoOrientState.qml", Component.PreferSynchronous);
                verify(component.status === Component.Ready, "original_auto_orient_component");
                Qt.exit(0);
            } catch (error) { fail(error); }
        });
        task.start();
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); orient(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 180000; running: true; onTriggered: check.fail("deadline")
    }
}
