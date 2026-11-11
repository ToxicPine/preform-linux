import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property Native.ProjectLoader project: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Component placementComponent: Component {
        LibPreForm.QmlPlaceSupports {
            Component.onDestruction: {
                check.helperDestroyed = true;
                if (check.argument("--case") === "lifetime")
                    Qt.callLater(check.startRetainedTask);
            }
        }
    }
    property var placement
    property bool helperDestroyed: false
    readonly property QtObject foreign: QtObject {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property var imported
    property var oldScene
    property var settings
    property var task
    property var handles: []
    property string oldId
    property real oldVolume: 0
    property real oldSupportedVolume: 0
    property int oldContacts: 0
    property int phase: 0
    property int observedStatus: -1
    property var resultScene
    readonly property Timer cancelRunning: Timer {
        interval: 1
        onTriggered: check.task.cancel()
    }

    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "place_supports",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            status: observedStatus, line: typeof error === "string" ? 0 : error.lineNumber,
            hasPlacementError: placement ? placement.qml_getError().length > 0 : false,
            hasWarning: placement ? placement.qml_getWarning().length > 0 : false,
            oldId: oldId, resultIds: resultScene ? resultScene.modelIds.map(String) : [],
            resultVolume: resultScene ? resultScene.visibleModelsVolume_withoutSupports_mm3 : 0}));
        Qt.exit(1);
    }
    function start(handle, callback) {
        verify(handle, "task_missing");
        task = handle;
        handles.push(handle);
        handle.returning.connect(callback);
        handle.start();
    }
    function startRetainedTask() { task.start(); }
    function untouched() {
        verify(String(info.scene.modelIds[0]) === oldId && info.scene.modelCount === 1
            && info.scene.visibleModelsVolume_withoutSupports_mm3 === oldVolume
            && info.scene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume
            && !history.canUndo && !history.canRedo, "live_scene_changed");
    }
    function meshLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "mesh_load");
            imported = mesh.resultScene();
            verify(imported && imported.modelCount === 1 && imported.haveSupportsModelIds.length === 0,
                "import_scene");
            verify(info.scene.modelCount === 0, "mesh_changed_project");
            phase = 1;
            start(project.createTask(argument("--target-form")), projectLoaded);
        } catch (error) { fail(error); }
    }
    function projectLoaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && project.applyResult(), "project_load");
            history.clear();
            oldScene = info.scene;
            verify(oldScene.modelCount === 1 && oldScene.haveSupportsModelIds.length === 1,
                "target_supports");
            oldId = String(oldScene.modelIds[0]);
            oldVolume = oldScene.visibleModelsVolume_withoutSupports_mm3;
            oldSupportedVolume = oldScene.visibleModelsVolume_withSupports_mm3;
            oldContacts = oldScene.qml_modelIdToModel(oldId).supports.numContactLocations();
            settings = resolver.supportKnobs(info.activePrintSetting);
            verify(settings && oldContacts > 0, "target_knobs");
            verify(placement.qml_getResultScene().modelCount === 0, "premature_result");
            verify(!placement.qml_createTask(foreign, imported, [oldId], settings), "foreign_scene_accepted");
            verify(!placement.qml_createTask(oldScene, imported, [oldId], foreign), "foreign_knobs_accepted");
            verify(!placement.qml_createTask(oldScene, imported, ["invalid"], settings), "invalid_id_accepted");
            verify(!placement.qml_createTask(oldScene, imported,
                ["{11111111-1111-1111-1111-111111111111}"], settings), "foreign_id_accepted");
            const selected = argument("--case") === "empty" ? [] : [oldId];
            task = placement.qml_createTask(oldScene, imported, selected, settings);
            verify(task && placement.qml_getError().length > 0 && placement.qml_getWarning() === "",
                "prepare_replace");
            verify(!placement.qml_createTask(oldScene, imported, selected, settings), "overlapping_replace_accepted");
            handles.push(task);
            task.returning.connect(function(result) {
                Qt.callLater(function() { replaced(result); });
            });
            phase = 2;
            untouched();
            if (argument("--case") === "cancel") task.cancel();
            else if (argument("--case") === "lifetime") {
                placement.destroy();
                placement = null;
                imported.destroy();
                imported = null;
                gc();
            } else {
                task.start();
                if (argument("--case") === "cancel_running") cancelRunning.start();
            }
        } catch (error) { fail(error); }
    }
    function replaced(status) {
        try {
            observedStatus = status;
            phase = 3;
            untouched();
            if (argument("--case") === "lifetime") {
                verify(status === Task.I_Task.Succeeded && helperDestroyed, "task_outlived_helper");
                Qt.exit(0);
                return;
            }
            if (argument("--case").startsWith("cancel")) {
                verify(status === Task.I_Task.Canceled, "cancel_status");
                verify(placement.qml_getResultScene().modelCount === 0, "canceled_result");
                Qt.exit(0);
                return;
            }
            verify(status === Task.I_Task.Succeeded && placement.qml_getError() === "", "replace_failed");
            const result = placement.qml_getResultScene();
            resultScene = result;
            verify(result && result.modelCount === 1, "replacement_model_count");
            const volume = result.visibleModelsVolume_withoutSupports_mm3;
            if (argument("--case") === "empty") {
                verify(result.hasModel(oldId) && volume === oldVolume && result.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume,
                    "empty_selection_changed_scene");
                Qt.exit(0);
                return;
            }
            const resultId = String(result.modelIds[0]);
            verify(!result.hasModel(oldId) && result.hasModel(resultId), "replacement_identity");
            const ratio = volume / oldVolume;
            const expected = argument("--case") === "identical" ? 1
                : argument("--case") === "warning" ? 0.001 : 1.728;
            verify(Math.abs(ratio - expected) < 0.0001, "replacement_volume");
            if (argument("--case") === "warning") {
                verify(placement.qml_getWarning().length > 0, "missing_clamp_warning");
                const replacement = result.qml_modelIdToModel(resultId);
                verify(!replacement.hasSupports || replacement.supports.numContactLocations() < oldContacts,
                    "warning_kept_all_contact_points");
            } else {
                verify(placement.qml_getWarning() === "", "unexpected_warning");
                verify(result.haveSupportsModelIds.length === 1
                    && result.qml_modelIdToModel(resultId).supports.numContactLocations() > 0,
                    "replacement_supports");
            }
            verify(oldScene.visibleModelsVolume_withoutSupports_mm3 === oldVolume
                && oldScene.qml_modelIdToModel(oldId).supports.numContactLocations() === oldContacts,
                "source_snapshot_changed");
            verify(commands.pushScene(result, "Replace model"), "commit_replacement");
            verify(Math.abs(info.scene.visibleModelsVolume_withoutSupports_mm3 - volume) < 0.000001
                && history.canUndo, "commit_geometry");
            history.undo();
            verify(info.scene.visibleModelsVolume_withSupports_mm3 === oldSupportedVolume
                && info.scene.qml_modelIdToModel(oldId).supports.numContactLocations() === oldContacts
                && !history.canUndo && history.canRedo, "undo_replacement");
            history.redo();
            verify(Math.abs(info.scene.visibleModelsVolume_withoutSupports_mm3 - volume) < 0.000001
                && info.scene.haveSupportsModelIds.length === result.haveSupportsModelIds.length && !history.canRedo,
                "redo_replacement");
            if (argument("--case") === "changed") {
                verify(!placement.qml_createTask(foreign, imported, [], settings)
                    && placement.qml_getError().length > 0
                    && placement.qml_getResultScene().modelCount === 0, "invalid_request_retained_result");
                phase = 4;
                start(placement.qml_createTask(info.scene, imported, [], settings), function(nextStatus) {
                    try {
                        verify(nextStatus === Task.I_Task.Succeeded && placement.qml_getError() === ""
                            && placement.qml_getResultScene().visibleModelsVolume_withoutSupports_mm3 === volume,
                            "reuse_after_invalid_request");
                        Qt.exit(0);
                    } catch (error) { fail(error); }
                });
                return;
            }
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            placement = placementComponent.createObject(check);
            verify(placement, "placement_object");
            history.clear();
            start(mesh.createTask(argument("--source-url")), meshLoaded);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
