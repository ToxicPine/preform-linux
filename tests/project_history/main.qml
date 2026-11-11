import QtQml
import LibPreForm 1.0 as LibPreForm
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property var history: LibPreForm.AppState.commandHistory
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.ProjectModifiedTracker tracker: Native.ProjectModifiedTracker {}
    readonly property bool boundCanUndo: history.canUndo
    readonly property bool boundCanRedo: history.canRedo
    readonly property string boundName: Native.ProjectInfo.activeBuildVolumeName
    property bool attemptReentry: false
    property bool reentryRejected: false
    property int notifications: 0
    readonly property Connections changes: Connections {
        target: check.history
        function onCanUndoChanged() {
            check.notifications++;
            if (check.attemptReentry) {
                check.history.clear();
                check.reentryRejected = check.factory.duplicateBuildVolume(0) === -1;
            }
        }
    }

    function verify(condition, code) {
        if (!condition) throw code;
    }

    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "project_history",
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }

    onTriggered: {
        try {
            const info = Native.ProjectInfo;
            const original = info.activeBuildVolumeName;
            tracker.startProjectTracking();
            verify(history === Native.CommandHistory, "app_state_history");
            verify(!boundCanUndo && !boundCanRedo && history.undoString === "" && history.redoString === "",
                "initial_history");
            history.undo();
            history.redo();
            attemptReentry = true;
            factory.renameBuildVolume(0, "Renamed λ");
            attemptReentry = false;
            verify(boundName === "Renamed λ" && boundCanUndo && !boundCanRedo && history.undoString.length > 0,
                "rename_state");
            verify(tracker.isProjectDirty, "rename_dirty_state");
            verify(reentryRejected && info.buildVolumeCount === 1, "reentrant_command");
            const renameLabel = history.undoString;
            history.undo();
            verify(boundName === original && !boundCanUndo && boundCanRedo && history.redoString === renameLabel,
                "undo_volume_name");
            verify(!tracker.isProjectDirty, "undo_dirty_state");
            history.redo();
            verify(boundName === "Renamed λ" && boundCanUndo && !boundCanRedo,
                "redo_rename");
            verify(factory.duplicateBuildVolume(0) === 1 && info.buildVolumeCount === 2,
                "duplicate_volume");
            factory.switchToBuildVolume(1);
            verify(info.activeBuildVolumeIndex === 1, "one_off_switch");
            history.undo();
            verify(info.buildVolumeCount === 1 && info.activeBuildVolumeIndex === 0 && boundCanRedo,
                "undo_after_switch");
            history.redo();
            verify(info.buildVolumeCount === 2, "redo_duplicate");
            factory.renameBuildVolume(1, "Secondary β");
            factory.removeBuildVolume(1);
            verify(info.buildVolumeCount === 1, "remove_volume");
            history.undo();
            verify(info.buildVolumeCount === 2, "undo_remove");
            factory.switchToBuildVolume(1);
            verify(boundName === "Secondary β", "undo_remove_volume_data");
            verify(boundCanRedo, "switch_redo_branch");
            factory.renameBuildVolume(1, "New branch γ");
            verify(!boundCanRedo && history.redoString === "", "new_branch_redo");
            history.redo();
            verify(boundName === "New branch γ", "abandoned_redo");
            history.undo();
            verify(boundName === "Secondary β", "new_branch_undo");
            history.clear();
            verify(!boundCanUndo && !boundCanRedo && history.undoString === "" && history.redoString === ""
                && info.buildVolumeCount === 2 && boundName === "Secondary β" && notifications > 0,
                "clear_history");
            Qt.exit(0);
        } catch (error) {
            check.fail(error);
        }
    }
}
