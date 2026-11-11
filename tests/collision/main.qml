import QtQml
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import CollisionDetection 1.0 as Collision
import NativeCollisionFixture 1.0
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Window view: Window { width: 200; height: 200; visible: true }
    readonly property CollisionFixture fixture: CollisionFixture {}
    readonly property Native.ModelLoader loader: Native.ModelLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property var factory: Collision.CollisionDetectionTaskFactory
    property var task
    property var future
    property var original
    property var copy
    property var cache
    readonly property QtObject algorithm: QtObject { property bool active: false }
    property int phase: 0
    readonly property Timer deadline: Timer {
        interval: 120000
        running: true
        onTriggered: check.fail("deadline")
    }
    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(code) {
        console.error(JSON.stringify({event: "test_failure", case: "collision",
            code: typeof code === "string" ? code : "qml_exception", phase: phase,
            line: typeof code === "object" ? code.lineNumber : null}));
        Qt.exit(1);
    }
    function run(handle, callback) {
        verify(handle !== null, "missing_task");
        task = handle;
        handle.returning.connect(callback);
        handle.start();
    }
    function fresh() {
        future = factory.qml_makeFutureCollisionDetectionResult();
        verify(future && !future.isFinished && future.data === null, "initial_future");
        verify(fixture.watch(future), "signal_observers");
    }
    function collision(scene, callback) {
        fresh();
        const handle = factory.qml_makeCollisionDetectionTask(scene, future);
        verify(handle && handle.name() === "CollisionDetectionTask"
            && handle.returnStatus === Task.I_Task.Initial, "collision_task_contract");
        if (phase === 4) fixture.disposeObject(scene);
        run(handle, callback);
    }
    function finished(status, count) {
        verify(status === Task.I_Task.Succeeded, "task_failed");
        verify(future.isFinished && future.data && future.data.modelIds.length === count,
            "collision_ids");
        verify(fixture.uuidIds(future.data), "ids_not_uuids");
        verify(JSON.stringify(fixture.events()) === '["data","finished"]', "publication_signals");
    }
    function emptyDone(status) {
        try {
            finished(status, 0);
            const root = argument("--test-root");
            verify(fixture.save(factory, root + "factory.json")
                && fixture.save(future, root + "future.json")
                && fixture.save(future.data, root + "result.json"), "save_contract");
            copy = future.getDataCopy();
            verify(copy && copy !== future.data && copy.modelIds.length === 0, "result_copy");
            future.data = copy;
            verify(JSON.stringify(fixture.events()) === '["data","finished","data","finished"]'
                && future.data !== copy,
                "assignment_copy_or_signals");
            fixture.disposeObject(future);
            future = null;
            verify(copy.modelIds.length === 0, "snapshot_lifetime");
            phase = 1;
            run(loader.createTask(argument("--mesh-url")), imported);
        } catch (error) { fail(error); }
    }
    function imported(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "import_failed");
            const scene = loader.resultScene();
            verify(scene && scene.modelCount === phase, "imported_model_count");
            verify(commands.pushScene(scene, "Collision test"), "commit_import");
            if (phase === 1) {
                phase = 2;
                run(loader.createTask(argument("--mesh-url")), imported);
                return;
            }
            original = scene;
            const overlapping = fixture.positioned(scene, 0);
            verify(overlapping && overlapping.modelCount === 2, "positioned_scene");
            verify(commands.pushScene(overlapping, "Overlap test"), "commit_overlap");
            phase = 3;
            collision(overlapping, overlapDone);
        } catch (error) { fail(error); }
    }
    function overlapDone(status) {
        try {
            finished(status, 2);
            const expected = original.modelIds.map(String).sort();
            verify(JSON.stringify(future.data.modelIds.map(String).sort()) === JSON.stringify(expected),
                "wrong_colliding_models");
            copy = future.getDataCopy();
            const separated = fixture.positioned(original, 40);
            verify(separated && separated.modelCount === 2, "separated_scene");
            phase = 4;
            collision(separated, separatedDone);
        } catch (error) { fail(error); }
    }
    function separatedDone(status) {
        try {
            finished(status, 0);
            verify(copy.modelIds.length === 2, "old_result_changed");
            phase = 5;
            fresh();
            task = factory.qml_makeCollisionDetectionTask(original, future);
            task.returning.connect(canceledDone);
            task.cancel();
        } catch (error) { fail(error); }
    }
    function canceledDone(status) {
        try {
            verify(status === Task.I_Task.Canceled && !future.isFinished
                && future.data === null && fixture.events().length === 0,
                "canceled_task_published");
            phase = 6;
            fresh();
            task = factory.qml_makeCollisionDetectionTask(original, future);
            task.returning.connect(discardedDone);
            task.start();
            fixture.disposeObject(future);
            future = null;
        } catch (error) { fail(error); }
    }
    function discardedDone(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "discarded_future_task_failed");
            phase = 7;
            const component = Qt.createComponent("qrc:/lib/UI/qml/UI/Scene/ModelCollisionCache.qml");
            verify(component.status === Component.Ready, "original_cache_unavailable");
            cache = component.createObject(view.contentItem, {algoState: algorithm});
            verify(cache && !cache.hasCollisions && cache.drawCollisions, "original_cache_initial");
            cache.collisionDetectionInProgressChanged.connect(function() {
                if (!cache.collisionDetectionInProgress) Qt.callLater(cacheDone);
            });
            cache.computeCollisions();
            cache.computeCollisions();
        } catch (error) { fail(error); }
    }
    function cacheDone() {
        try {
            if (phase !== 7 || cache.collisionDetectionInProgress) return;
            verify(cache.hasCollisions && cache.collisionModelIds.length === 2, "original_cache_result");
            algorithm.active = true;
            verify(!cache.drawCollisions, "algorithm_overlay_visibility");
            phase = 8;
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        running = false;
        try { collision(null, emptyDone); } catch (error) { fail(error); }
    }
}
