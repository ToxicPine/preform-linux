import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    id: test
    interval: 1
    running: true
    readonly property Native.ProjectTasks factory: Native.ProjectTasks {}
    readonly property Native.ProjectModifiedTracker tracker: Native.ProjectModifiedTracker {}
    readonly property string boundJobTitle: tracker.jobTitle
    readonly property bool boundActiveDirty: tracker.isActiveBuildVolumeDirty
    property int dirtySignals: 0
    property int activeDirtySignals: 0
    property int urlSignals: 0
    property int hasUrlSignals: 0
    property int stagedSignals: 0
    readonly property Connections notifications: Connections {
        target: test.tracker
        function onIsProjectDirtyChanged() { test.dirtySignals++; }
        function onIsActiveBuildVolumeDirtyChanged() { test.activeDirtySignals++; }
        function onProjectUrlChanged() { test.urlSignals++; }
        function onHasProjectUrlChanged() { test.hasUrlSignals++; }
        function onStageProjectNameChanged() { test.stagedSignals++; }
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function rename(index, name) {
        factory.renameBuildVolume(index, name);
    }

    function projectName(name) {
        factory.setProjectName(name);
        Native.ProjectInfo.projectNameChanged();
    }

    onTriggered: {
        try {
            const info = Native.ProjectInfo;
            verify(info.buildVolumeCount === 1, "Unexpected initial native project");
            const originalName = info.activeBuildVolumeName;
            const originalProject = info.projectName;
            verify(!tracker.isProjectDirty && tracker.isProjectEmpty && tracker.isActiveBuildVolumeEmpty,
                "Disabled tracker is not initially clean and empty");
            rename(0, "Before tracking λ");
            verify(!tracker.isProjectDirty && dirtySignals === 0, "Disabled tracker observed a modification");
            rename(0, originalName);
            projectName("Project name before scene tracking");
            verify(tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty,
                "Project naming incorrectly depends on scene tracking");
            tracker.resetProjectTracking();
            verify(!tracker.isProjectDirty, "Reset before scene tracking did not snapshot project name");
            projectName(originalProject);
            tracker.startProjectTracking();
            const baselineDirtySignals = dirtySignals;
            verify(!tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty && tracker.isProjectEmpty,
                "Tracking did not establish a clean baseline");
            verify(tracker.projectDisplayName.length > 0, "Native fallback project display name is missing");
            verify(tracker.jobTitle === info.activeBuildVolumeDisplayName, "Job title differs from the native active volume");

            rename(0, "Edited β");
            verify(tracker.isProjectDirty && tracker.isActiveBuildVolumeDirty && tracker.isProjectEmpty,
                "Renaming an empty build volume did not mark it dirty");
            verify(dirtySignals === baselineDirtySignals + 1 && activeDirtySignals === 1, "Dirty-state notifications are missing");
            rename(0, originalName);
            verify(!tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty,
                "Reverting a name did not clear dirty state");

            projectName("Unsaved project γ");
            verify(tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty, "Project name was not tracked independently");
            verify(tracker.projectDisplayName === "Unsaved project γ", "Project display name did not follow the native project");
            rename(0, "Save this volume");
            const activeBeforeReset = activeDirtySignals;
            tracker.resetActiveBuildVolumeTracking();
            verify(!tracker.isActiveBuildVolumeDirty && tracker.isProjectDirty,
                "Partial save cleared an unsaved project name");
            verify(activeDirtySignals === activeBeforeReset + 1, "Partial save did not notify active dirty-state bindings");
            projectName(originalProject);
            verify(!tracker.isProjectDirty, "Reverting project name did not clear dirty state");

            rename(0, "Full reset");
            const beforeFullReset = activeDirtySignals;
            tracker.resetProjectTracking();
            verify(!tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty,
                "Full save did not clear dirty state");
            verify(activeDirtySignals === beforeFullReset + 1, "Full save did not notify active dirty-state bindings");

            const title = tracker.jobTitle;
            tracker.stagedProjectName = "Staged δ";
            verify(tracker.stagedProjectName === "Staged δ" && stagedSignals === 1,
                "Staged project name did not round-trip");
            verify(!tracker.isProjectDirty && tracker.jobTitle === title, "Staging a name modified the project");
            tracker.projectUrl = "file:///tmp/project-%CE%BB.form";
            verify(tracker.hasProjectUrl && urlSignals === 1 && hasUrlSignals === 1,
                "Project URL notifications failed");
            tracker.projectUrl = "file:///tmp/other.form";
            verify(urlSignals === 2 && hasUrlSignals === 1, "Changing a nonempty URL emitted a spurious presence notification");
            tracker.resetProjectUrl();
            verify(!tracker.hasProjectUrl && String(tracker.projectUrl) === "" && hasUrlSignals === 2,
                "Resetting project URL failed");
            verify(!tracker.isProjectDirty, "URL changes modified the project");

            const added = factory.duplicateBuildVolume(0);
            verify(added === 1, "Native build-volume duplication failed");
            verify(tracker.isProjectDirty && tracker.isProjectEmpty,
                "Adding an empty build volume was not a structural modification");
            tracker.resetBuildVolumeTracking(1);
            verify(tracker.isProjectDirty, "Partial save cleared a structural modification");
            factory.switchToBuildVolume(0);
            tracker.resetProjectTracking();
            verify(!tracker.isProjectDirty && tracker.isProjectEmpty, "Full reset did not accept the new project structure");
            rename(1, "Other volume changed");
            verify(tracker.isProjectDirty && !tracker.isActiveBuildVolumeDirty, "Inactive volume modification was not tracked independently");
            factory.switchToBuildVolume(1);
            verify(info.activeBuildVolumeIndex === 1 && boundActiveDirty,
                "Switching volumes did not update the active dirty-state binding");
            verify(boundJobTitle === info.activeBuildVolumeDisplayName,
                "Switching volumes did not update the job title binding");
            factory.switchToBuildVolume(0);
            verify(!boundActiveDirty, "Switching back to a clean volume retained dirty state");
            tracker.resetBuildVolumeTracking(0);
            verify(tracker.isProjectDirty, "Saving the active volume cleared an unsaved inactive volume");
            tracker.resetBuildVolumeTracking(1);
            verify(!tracker.isProjectDirty, "Saving the modified volume did not clear its dirty state");
            factory.removeBuildVolume(1);
            verify(info.buildVolumeCount === 1, "Native removal did not remove the second build volume");
            verify(tracker.isProjectDirty && tracker.isProjectEmpty,
                "Removing an empty build volume was not a structural modification");
            tracker.resetActiveBuildVolumeTracking();
            verify(tracker.isProjectDirty, "Partial save cleared a removed build volume");
            tracker.resetProjectTracking();
            verify(!tracker.isProjectDirty, "Full reset did not accept build-volume removal");
            tracker.resetBuildVolumeTracking(-1);
            tracker.resetBuildVolumeTracking(999);
            verify(!tracker.isProjectDirty, "Invalid reset index corrupted tracker state");
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
