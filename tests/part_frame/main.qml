import QtQuick
import LibPreForm.Native 1.0 as Native
import PartFrame 1.0 as Frame
import Task 1.0 as Task
import NativeFrameFixture 1.0

Item {
    id: check
    readonly property FrameFixture fixture: FrameFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    readonly property Component controllerFactory: Component { Frame.Controller {} }
    property var controller
    property var task
    property var futureScene
    property var futureError
    property var observed
    property string phase: "load"
    property real sourceVolume
    property var sourceIds
    property int changes: 0
    function argument(name) { const a = Qt.application.arguments; return a[a.indexOf(name) + 1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "part_frame", mode: argument("--mode"), phase: phase,
            code: typeof error === "string" ? error : "qml_exception", observed: observed,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function ids(scene) { return Array.from(scene.modelIds, String).sort().join(","); }
    function loaded() {
        phase = "inputs";
        const info = Native.ProjectInfo;
        sourceIds = Array.from(info.scene.modelIds, String);
        verify(sourceIds.length === 2, "native_fixture_models");
        verify(fixture.rename(Native.CommandHistory, info, sourceIds[0], "Frame 1")
            && fixture.rename(Native.CommandHistory, info, sourceIds[1], "Frame 3"), "rename_fixture");
        verify(fixture.select(Native.CommandHistory, info, sourceIds), "select_fixture");
        controller = controllerFactory.createObject(check, {scene: info.scene});
        verify(controller && controller.scene.modelCount === 2, "constructed_controller");
        const first = controller.scene;
        const second = controller.scene;
        verify(first !== second && ids(first) === ids(second), "independent_scene_snapshots");
        controller.sceneChanged.connect(function() { ++changes; });
        controller.scene = null;
        controller.scene = second;
        verify(changes === 0, "null_and_equal_scenes_silent");
        verify(fixture.save(controller, argument("--test-root") + "controller.json")
            && fixture.save(Frame.TaskFactory, argument("--test-root") + "factory.json"), "contracts");
        sourceVolume = info.scene.visibleModelsVolume_withSupports_mm3;
        futureScene = scenes.makeFutureScene();
        futureError = Task.FuturePrimitiveFactory.makeFutureQString();
        verify(futureScene && futureError && !futureScene.isFinished && !futureError.isFinished, "pending_futures");
        task = Frame.TaskFactory.qml_makeCreateFrameTask(futureScene, futureError, controller);
        verify(task, "native_task");
        if (argument("--mode") === "ownership") {
            const sceneAlias = fixture.cloneFuture(futureScene);
            const errorAlias = fixture.cloneFuture(futureError);
            verify(sceneAlias && errorAlias && fixture.drop(futureScene) && fixture.drop(futureError)
                && fixture.drop(controller), "independent_task_ownership");
            futureScene = sceneAlias;
            futureError = errorAlias;
            controller = null;
        }
        task.returning.connect(completed);
        phase = "running";
        if (argument("--mode") === "cancel") task.cancel();
        task.start();
    }
    function completed(status) {
        try {
            phase = "result";
            observed = {status: status, sceneReady: futureScene.isFinished,
                errorReady: futureError.isFinished, haveError: Boolean(futureError.data)};
            const info = Native.ProjectInfo;
            verify(ids(info.scene) === sourceIds.slice().sort().join(",")
                && info.scene.visibleModelsVolume_withSupports_mm3 === sourceVolume,
                "input_scene_immutable");
            const mode = argument("--mode");
            if (mode === "cancel") {
                verify(status === Task.I_Task.Canceled && !futureScene.isFinished
                    && futureError.isFinished && futureError.data === "Unexpected error happened during framing",
                    "native_cancellation");
            } else if (mode === "unsupported" || mode === "mini") {
                verify(status === Task.I_Task.Succeeded && !futureScene.isFinished && futureError.isFinished
                    && futureError.data === "All selected models must be supported and fully rafted before creating a frame.",
                    "original_support_error");
            } else {
                verify(status === Task.I_Task.Succeeded && futureScene.isFinished
                    && !futureError.isFinished && !futureError.data, "native_frame_result");
                const result = futureScene.data;
                const roots = fixture.items(result);
                observed = roots;
                verify(roots && roots.length === 1 && roots[0].kind === 1 && roots[0].geometryKind === 1
                    && roots[0].children.length === 2 && roots[0].name === "Frame 2", "frame_group_and_unique_name");
                verify(result.visibleModelsVolume_withSupports_mm3 > sourceVolume
                    && result.allVisibleModelsAreInBuildVolume, "real_frame_geometry");
                const copy = futureScene.getDataCopy();
                verify(copy && copy !== result && JSON.stringify(fixture.items(copy)) === JSON.stringify(roots),
                    "independent_result_copy");
                verify(project.pushScene(scenes.makeCopy(result), "Create Frame"), "commit_frame");
                verify(fixture.items(info.scene).length === 1, "committed_frame");
                Native.CommandHistory.undo();
                verify(fixture.items(info.scene).length === 2 && info.scene.visibleModelsVolume_withSupports_mm3 === sourceVolume,
                    "undo_frame");
                Native.CommandHistory.redo();
                verify(fixture.items(info.scene)[0].name === "Frame 2", "redo_frame");
                const component = Qt.createComponent("qrc:/lib/SLA/UI/qml/SLACreateFrameState.qml", Component.PreferSynchronous);
                verify(component.status === Component.Ready, "original_frame_state");
            }
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); loaded(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 180000; running: true; onTriggered: check.fail("deadline") }
}
