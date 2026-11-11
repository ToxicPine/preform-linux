import QtQuick
import UI 1.1 as UI
import UI.Base as Base
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import ".." as Test

Test.SaveWindow {
    id: check
    property int thumbnails: 0
    readonly property bool autosave: mode === "original_autosave"
    readonly property Base.Action saveAction: Base.Action {
        actionName: "save_as"
        property var buildVolumeIndices: null
        Component.onCompleted: UI.Actions.saveAsFile = saveAction
    }
    UI.ProgressArea { id: progress; anchors.bottom: parent.bottom; width: parent.width }
    Base.StateMachine {
        id: flow
        stateName: "save-test"
        initialState: saveState
        PreForm.NewSaveFORMState {
            id: saveState
            stateName: "original-save"
            progressArea: progress
            autoSaveUrl: check.autosave ? check.destination : null
            onReturnSucceeded: {
                try {
                    const tracker = PreForm.AppState.projectModifiedTracker;
                    verify(thumbnails === (check.autosave ? 0 : 1), "original_save_thumbnails");
                    verify(check.autosave ? tracker.isProjectDirty && !tracker.hasProjectUrl
                        : !tracker.isProjectDirty && tracker.hasProjectUrl
                            && String(tracker.projectUrl) === String(check.destination), "original_save_tracking");
                    verify(fixture.save({mode:mode, status:0, thumbnails:thumbnails, frames:frames()}, root),
                        "original_save_result_failed");
                    Qt.exit(0);
                } catch (error) { fail(error); }
            }
            onReturnAborted: fail("original_save_aborted")
        }
    }
    Connections {
        target: fixture
        function onThumbnailsReady() { check.thumbnails++; }
    }
    onReady: {
        try {
            factory.setProjectName("Live project λ");
            factory.renameBuildVolume(0, "Primary λ");
            verify(factory.duplicateBuildVolume(0) === 1, "save_duplicate_failed");
            factory.renameBuildVolume(1, "Secondary β");
            PreForm.AppState.projectModifiedTracker.startProjectTracking();
            factory.renameBuildVolume(0, "Primary edited");
            if (!autosave) PreForm.AppState.projectModifiedTracker.projectUrl = destination;
            verify(fixture.describe(saveState.controller, root), "save_contract_write_failed");
            verify(fixture.observe(saveState.controller), "save_signal_observer_failed");
            flow.running = true;
        } catch (error) { fail(error); }
    }
}
