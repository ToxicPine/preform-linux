import QtQuick
import QtQml.StateMachine as SM
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Item {
    id: check
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    property var initialTask
    property string originalIds
    property string originalSupports
    property int originalCount
    property int originalVolumes
    property bool targetChanged: false
    property string changedIds
    property string changedSupports
    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function ids(scene) { return JSON.stringify(scene.modelIds.map(String).sort()); }
    function supports(scene) { return JSON.stringify(scene.haveSupportsModelIds.map(String).sort()); }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_stl_ui",
            code: typeof error === "string" ? error : "qml_exception",
            targetChanged: targetChanged}));
        Qt.exit(1);
    }
    function begin() {
        history.clear();
        originalIds = ids(info.scene);
        originalCount = info.scene.modelCount;
        originalSupports = supports(info.scene);
        originalVolumes = info.buildVolumeCount;
        machine.start();
    }
    SM.StateMachine {
        id: machine
        initialState: importer
        LibPreForm.ImportSTLOBJState {
            id: importer
            headlessMode: true
            shouldGroupImportedModels: check.argument("--case").endsWith("group")
            importedModelsGroupName: check.argument("--case") === "empty_group" ? "" : "Imported Set α"
            fileUrls: check.argument("--second-url")
                ? [check.argument("--source-url"), check.argument("--second-url")]
                : [check.argument("--source-url")]
            onEntered: {
                if (check.argument("--case") === "change_target") {
                    check.factory.duplicateBuildVolume(0);
                    check.targetChanged = true;
                    check.changedIds = check.ids(check.info.scene);
                    check.changedSupports = check.supports(check.info.scene);
                }
            }
            onReturnSucceeded: {
                try {
                    check.verify(check.argument("--case") !== "invalid" && !check.targetChanged,
                        "unexpected_success");
                    check.verify(check.info.scene.modelCount === check.originalCount + fileUrls.length
                        + (check.argument("--case") === "multiple_group" ? 1 : 0)
                        && check.history.canUndo, "import_not_committed");
                    const importedIds = check.ids(check.info.scene);
                    check.history.undo();
                    check.verify(check.ids(check.info.scene) === check.originalIds
                        && check.supports(check.info.scene) === check.originalSupports
                        && !check.history.canUndo && check.history.canRedo, "undo_import");
                    check.history.redo();
                    check.verify(check.ids(check.info.scene) === importedIds
                        && check.history.canUndo && !check.history.canRedo, "redo_import");
                    Qt.exit(0);
                } catch (error) { check.fail(error); }
            }
            onReturnAborted: {
                try {
                    check.verify(check.argument("--case") === "invalid" || check.targetChanged,
                        "unexpected_abort");
                    check.verify(check.info.scene.modelCount === check.originalCount
                        && check.ids(check.info.scene) === (check.targetChanged ? check.changedIds : check.originalIds)
                        && check.supports(check.info.scene) === (check.targetChanged ? check.changedSupports : check.originalSupports),
                        "aborted_import_changed_scene");
                    if (check.targetChanged) {
                        check.verify(check.info.buildVolumeCount === check.originalVolumes + 1,
                            "target_change_missing");
                        check.history.undo();
                        check.verify(!check.history.canUndo
                            && check.info.buildVolumeCount === check.originalVolumes
                            && check.ids(check.info.scene) === check.originalIds
                            && check.supports(check.info.scene) === check.originalSupports,
                            "aborted_import_added_command");
                    } else check.verify(!check.history.canUndo && !check.history.canRedo,
                        "invalid_import_changed_history");
                    Qt.exit(0);
                } catch (error) { check.fail(error); }
            }
        }
    }
    Timer {
        running: true
        interval: 1
        onTriggered: {
            try {
                if (!check.argument("--target-form")) check.begin();
                else {
                    check.initialTask = check.initial.createTask(check.argument("--target-form"));
                    check.verify(check.initialTask, "initial_task");
                    check.initialTask.returning.connect(function(status) {
                        try {
                            check.verify(status === Task.I_Task.Succeeded && check.initial.applyResult(),
                                "initial_load");
                            check.begin();
                        } catch (error) { check.fail(error); }
                    });
                    check.initialTask.start();
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer { running: true; interval: 90000; onTriggered: check.fail("timeout") }
}
