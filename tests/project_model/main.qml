import QtQml
import UI 1.1 as UI
import LibPreForm.Native 1.0 as Native
import NativeProjectModelFixture 1.0
import FeatureFlags 1.0 as Flags
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectModelFixture fixture: ProjectModelFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.ProjectItemModel model: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    readonly property UI.ProjectItemModel other: UI.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var task
    property var retainedData
    property var observed
    readonly property string technology: argument("--technology")
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function at(path) { return fixture.at(model, path); }
    function record(path) { return model.data(at(path), 258); }
    function valid(code) { const result=fixture.check(model); verify(result === "ok", code + "_" + result); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_model",
            code:typeof error === "string" ? error : "qml_exception", observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function loaded() {
        valid("loaded");
        verify(model.rowCount() === 1 && model.columnCount() === 1, "root_count");
        verify(model.getBuildVolumeIndexFor(at([0])) === 0, "root_volume_lookup");
        observed = {volume:model.getBuildVolumeIndexFor(at([0,0])),
            children:model.rowCount(at([0]))};
        verify(model.getBuildVolumeIndexFor(at([0,0])) === 0, "part_volume_lookup");
        verify(model.getBuildVolumeIndexFor(at([99])) === -1, "invalid_volume_lookup");
        verify(!model.data(fixture.at(other,[0]),258), "foreign_index");
        const volume = record([0]);
        verify(volume.active && volume.numberOfParts === Native.ProjectInfo.scene.modelCount
            && volume.numberOfVisibleParts === Native.ProjectInfo.scene.visibleModelCount,
            "volume_counts");
        verify(volume.materialName.length > 0 && volume.materialCode.length > 0, "material_fields");
        if (technology === "cage") {
            verify(model.rowCount(at([0])) === 1 && model.rowCount(at([0,0])) === 1,
                "cage_hierarchy");
            const cage = record([0,0]);
            verify(cage.type === 2 && cage.numChildren === 1 && cage.subTreeModelIds.length === 1,
                "cage_display");
            model.beginItemMove(at([0,0]));
            verify(model.isMovingGroup && model.moveCount === 2,"cage_drag_includes_geometry_and_part");
            model.endItemMove(at([0]));
            verify(model.rowCount(at([0])) === 1 && model.rowCount(at([0,0])) === 1,
                "same_volume_cage_drop_ignored");
            verify(model.getBuildVolumeIndexFor(at([0,0,0])) === 0, "nested_volume_lookup");
        } else {
            verify(model.rowCount(at([0])) === 2, "part_rows");
            verify(volume.printerFamilyName === (technology === "sls" ? "Fuse" : "Form")
                && volume.printerModelName === (technology === "sls" ? "1+" : "4"), "printer_fields");
            const item = record([0,0]);
            verify(item.type === 0 && item.numChildren === 0 && !item.hidden && item.active
                && item.subTreeModelIds.length === 1
                && String(item.subTreeModelIds[0]) === String(item.modelId), "part_fields");
        }
        const part = fixture.hold(at([0,0]));
        const root = fixture.hold(at([0]));
        retainedData = record([0,0]);
        fixture.observe(model);
        commands.renameBuildVolume(0, "Project tree α");
        verify(record([0]).name === "Project tree α" && record([0,0]) === retainedData,
            "stable_rename_data");
        verify(fixture.events().changes === 1 && fixture.events().insertions === 0
            && fixture.events().removals === 0 && fixture.events().resets === 0, "rename_notification");
        fixture.observe(model);
        model.handleBuildVolumeModified(0);
        model.handleBuildVolumeDataChanged(0);
        model.projectInfoProvider = Native.ProjectInfo;
        verify(fixture.events().changes === 0 && fixture.events().insertions === 0
            && fixture.events().removals === 0, "equal_snapshot_silent");
        const filtered = fixture.filter(model, "Needle");
        verify(filtered && filtered.rowCount() === 0, "initial_filter");
        commands.renameBuildVolume(0, "Needle α");
        verify(filtered.rowCount() === 1, "filter_observes_name_change");
        commands.renameBuildVolume(0, "Project tree α");
        verify(filtered.rowCount() === 0, "filter_observes_name_revert");
        verify(commands.duplicateBuildVolume(0) === 1, "duplicate_volume");
        valid("duplicated");
        verify(model.rowCount() === 2 && model.getBuildVolumeIndexFor(at([1,0])) === 1,
            "duplicate_rows");
        verify(model.data(fixture.held(part),258) === retainedData
            && model.getBuildVolumeIndexFor(fixture.held(root)) === 0, "persistent_duplicate");
        commands.switchToBuildVolume(1);
        verify(!record([0]).active && !retainedData.active && record([1]).active
            && record([1,0]).active, "active_propagation");
        verify(model.getSelectedCount() === Native.ProjectInfo.scene.selectedModelCount,
            "selected_count");
        const shifted = fixture.hold(at([1,0]));
        const shiftedData = record([1,0]);
        commands.removeBuildVolume(0);
        valid("removed_prefix");
        verify(model.rowCount() === 1 && model.getBuildVolumeIndexFor(fixture.held(shifted)) === 0
            && model.data(fixture.held(shifted),258) === shiftedData, "persistent_reindex");
        verify(model.getBuildVolumeIndexFor(fixture.held(part)) === -1 && retainedData === null,
            "removed_lifetime");
        Native.CommandHistory.undo();
        valid("undo_remove");
        verify(model.rowCount() === 2 && model.getBuildVolumeIndexFor(fixture.held(shifted)) === 1,
            "persistent_undo_reindex");
        Native.CommandHistory.redo();
        valid("redo_remove");
        fixture.observe(model);
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", true);
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", false);
        verify(fixture.events().insertions === 0 && fixture.events().removals === 0
            && fixture.events().changes === 0 && fixture.events().resets === 0,
            "no_edits_flag_silent");
        model.projectInfoProvider = null;
        verify(model.rowCount() === 0 && model.getSelectedCount() === 0, "detach");
        model.projectInfoProvider = Native.ProjectInfo;
        valid("reattach");
        verify(model.rowCount() === 1 && fixture.events().resets === 2, "provider_replacement_resets");
        if (technology === "sls") replaceProject();
        else Qt.exit(0);
    }
    function replaceProject() {
        verify(commands.duplicateBuildVolume(0) === 1, "replacement_duplicate");
        commands.renameBuildVolume(0, "Replacement α");
        commands.renameBuildVolume(1, "Replacement β");
        task = commands.saveProject(argument("--saved-url"));
        verify(task, "save_replacement_task");
        task.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded, "save_replacement");
                commands.removeBuildVolume(1);
                commands.renameBuildVolume(0, "Stale");
                retainedData = record([0]);
                fixture.observe(model);
                task = loader.createTask(argument("--saved-url"));
                task.returning.connect(loadedStatus => {
                    try {
                        verify(loadedStatus === Task.I_Task.Succeeded && loader.applyResult(), "reload_replacement");
                        valid("replacement");
                        observed = {volumes:[record([0]).name,record([1]).name],
                            active:[record([0]).active,record([1]).active],
                            providerActive:Native.ProjectInfo.activeBuildVolumeIndex};
                        verify(model.rowCount() === 2 && record([0]).name === "Replacement α"
                            && record([1]).name === "Replacement β"
                            && Native.ProjectInfo.activeBuildVolumeIndex >= 0
                            && Native.ProjectInfo.activeBuildVolumeIndex < 2
                            && record([0]).active === (Native.ProjectInfo.activeBuildVolumeIndex === 0)
                            && record([1]).active === (Native.ProjectInfo.activeBuildVolumeIndex === 1),
                            "replacement_volume_state");
                        verify(retainedData === null && fixture.events().insertions === 1
                            && fixture.events().removals === 1 && fixture.events().resets === 0,
                            "replacement_notifications");
                        Qt.exit(0);
                    } catch(error) { fail(error); }
                });
                task.start();
            } catch(error) { fail(error); }
        });
        task.start();
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(status => {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); loaded(); }
                catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
