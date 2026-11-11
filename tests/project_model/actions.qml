import QtQml
import LibPreForm.Native 1.0 as Native
import NativeProjectModelFixture 1.0
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectModelFixture fixture: ProjectModelFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Native.ProjectItemModel model: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    readonly property Native.ProjectItemModel fresh: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var task
    property var observed
    property var removedData
    property string phase: "load"
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function at(path) { return fixture.at(model, path); }
    function record(path) { return model.data(at(path), 258); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_model_actions",phase,
            code:typeof error === "string" ? error : "qml_exception", observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function selected(ids, code) {
        const actual = Array.from(Native.ProjectInfo.scene.selectedModelIds, String).sort();
        const expected = ids.map(String).sort();
        observed = {actual,expected};
        verify(actual.join(",") === expected.join(","), code);
        verify(model.getSelectedCount() === actual.length, code + "_count");
        verify(fixture.check(model) === "ok", code + "_indexes");
    }
    function leaves(node) {
        let result = [];
        for (let row=0; row<model.rowCount(node); ++row) {
            const index = model.index(row,0,node);
            const data = model.data(index,258);
            if (data.numChildren === 0) result.push(data);
            else result = result.concat(leaves(index));
        }
        return result;
    }
    function selectedLeaves(ids, code) {
        const actual = leaves(at([0])).filter(row => row.selected).map(row => String(row.modelId)).sort();
        const expected = ids.map(String).sort();
        observed = {actual,expected};
        verify(actual.join(",") === expected.join(","), code);
        verify(model.getSelectedCount() === Array.from(Native.ProjectInfo.scene.selectedModelIds).length,
            code + "_native_count");
        verify(fixture.check(model) === "ok", code + "_indexes");
    }
    function groupRange() {
        phase = "groups";
        const ids = [0,1,2,3].map(i => fixture.uuid(String(record([0,i]).modelId)));
        const names = [0,1,2,3].map(i => record([0,i]).name);
        verify(fixture.group(model.commandRunner,Native.ProjectInfo,ids.slice(0,2),"Group α"), "group_first");
        verify(fixture.group(model.commandRunner,Native.ProjectInfo,ids.slice(2),"Group β"), "group_second");
        verify(model.rowCount(at([0])) === 2 && record([0,0]).type === 1
            && record([0,1]).type === 1 && record([0,0]).numChildren === 2
            && record([0,1]).numChildren === 2, "native_groups");
        const left = [0,1].map(i => fixture.uuid(String(record([0,0,i]).modelId)));
        const right = [0,1].map(i => fixture.uuid(String(record([0,1,i]).modelId)));
        const before = Array.from(Native.ProjectInfo.scene.selectedModelIds, String).sort().join(",");
        fresh.selectUntil(fixture.at(fresh,[0,0,0]));
        verify(Array.from(Native.ProjectInfo.scene.selectedModelIds,String).sort().join(",") === before,
            "range_without_anchor");
        model.select(at([0,0,1]));
        selectedLeaves([left[1]], "group_child_select");
        model.selectUntil(at([0,1,0]));
        selectedLeaves([left[1],right[0]], "range_cross_group_boundaries");
        model.selectUntil(at([0,0,0]));
        selectedLeaves(left, "range_contracts_to_group");
        model.selectUntil(at([0,1,1]));
        selectedLeaves([left[1],...right], "range_expands_across_groups");
        model.select(at([0,0,0]));
        model.selectToggle(at([0,1,1]));
        model.selectUntil(at([0,1,0]));
        selectedLeaves([left[0],...right], "ctrl_selection_survives_shift");
        model.selectUntil(at([0,0,1]));
        selectedLeaves([...left,...right], "backward_group_boundaries");
        model.select(at([0,0,0]));
        model.selectUntil(at([0,0]));
        selectedLeaves([left[0]], "child_anchor_to_parent_ignored");
        model.renameSceneItem(at([0,0]), "Group renamed λ");
        verify(record([0,0]).name === "Group renamed λ", "group_rename");
        const afterNames = leaves(at([0])).map(row => row.name).sort().join(",");
        verify(afterNames === names.sort().join(","), "group_rename_preserves_child_names");
        Native.CommandHistory.undo();
        verify(record([0,0]).name !== "Group renamed λ", "undo_group_rename");
        const selectedBefore = Array.from(Native.ProjectInfo.scene.selectedModelIds,String).sort().join(",");
        verify(commands.duplicateBuildVolume(0) === 1, "second_volume");
        commands.switchToBuildVolume(0);
        model.selectUntil(at([1,0,0]));
        verify(Array.from(Native.ProjectInfo.scene.selectedModelIds,String).sort().join(",") === selectedBefore,
            "inactive_range_ignored");
        verify(fixture.check(model) === "ok", "final_indexes");
        Qt.exit(0);
    }
    function cacheRemoval() {
        const root = fixture.at(fresh,[0]);
        const child = fixture.at(fresh,[0,0]);
        const missing = fixture.at(fresh,[99]);
        verify(!fixture.removeRows(fresh,root,-1,1) && !fixture.removeRows(fresh,root,0,0)
            && !fixture.removeRows(fresh,root,4,1) && !fixture.removeRows(fresh,missing,0,1)
            && !fixture.removeRows(fresh,child,0,1) && !fixture.removeRows(fresh,at([0]),0,1),
            "invalid_cached_removals");
        const last = fixture.hold(fixture.at(fresh,[0,3]));
        const lastData = fresh.data(fixture.held(last),258);
        removedData = fresh.data(fixture.at(fresh,[0,1]),258);
        verify(fixture.removeRows(fresh,root,1,2) && fresh.rowCount(root) === 2,
            "cached_row_removal");
        verify(removedData === null && fresh.data(fixture.held(last),258) === lastData
            && Native.ProjectInfo.scene.modelCount === 4 && model.rowCount(at([0])) === 4,
            "cached_removal_preserves_native_project");
        fresh.handleBuildVolumeModified(0);
        verify(fresh.rowCount(root) === 4 && fresh.data(fixture.held(last),258) === lastData
            && fixture.check(fresh) === "ok", "native_refresh_restores_cached_rows");
        verify(fixture.removeRows(fresh,root,3,20) && fresh.rowCount(root) === 3,
            "cached_removal_clamps_count");
        fresh.handleBuildVolumeModified(0);
        verify(fresh.rowCount(root) === 4 && fixture.check(fresh) === "ok", "cached_tail_restore");
    }
    function loaded() {
        phase = "actions";
        const history = Native.CommandHistory;
        verify(model.rowCount(at([0])) === 4, "native_parts");
        cacheRemoval();
        const ids = [0,1,2,3].map(i => fixture.uuid(String(record([0,i]).modelId)));
        const names = [0,1,2,3].map(i => record([0,i]).name);
        const held = [0,1,2,3].map(i => fixture.hold(at([0,i])));
        const part = i => fixture.held(held[i]);
        const item = i => model.data(part(i),258);
        verify(commands.pushScene(scenes.copyWithModelsSelected(Native.ProjectInfo.scene,[]),
            "Clear selection"), "clear_initial_selection");
        const forwarding = fixture.forwardRunner(history);
        verify(forwarding, "forwarding_runner");
        model.commandRunner = forwarding;
        history.clear();
        model.select(at([0]));
        model.selectToggle(at([0]));
        model.renameSceneItem(at([0]), "Ignored root");
        model.toggleVisibility(at([0]));
        model.select(fixture.at(fresh,[0,0]));
        verify(!history.canUndo && fixture.runnerCounts(forwarding).owning === 0
            && fixture.runnerCounts(forwarding).oneOff === 0, "invalid_rows_ignored");
        model.select(part(0));
        selected([ids[0]], "select_one");
        const first = fixture.runnerCounts(forwarding).oneOff;
        verify(first === 1 && !history.canUndo, "selection_uses_configured_one_off_runner");
        fixture.observe(model);
        model.select(part(0));
        verify(fixture.runnerCounts(forwarding).oneOff === first
            && fixture.events().changes === 0, "equal_selection_silent");
        model.selectToggle(part(1));
        selected(ids.slice(0,2), "toggle_add");
        model.selectToggle(part(0));
        selected([ids[1]], "toggle_remove");
        verify(!history.canUndo, "selection_does_not_add_history");
        model.renameSceneItem(part(1), "Part 007");
        observed = {names:[item(0).name,item(1).name],
            canUndo:history.canUndo,counts:fixture.runnerCounts(forwarding)};
        verify(item(1).name === "Part 007" && item(0).name === names[0]
            && history.canUndo && fixture.runnerCounts(forwarding).owning === 1, "rename_uses_configured_owning_runner");
        history.undo();
        verify(item(1).name === names[1] && history.canRedo, "undo_rename");
        model.select(part(2));
        verify(history.canRedo, "selection_preserves_redo");
        history.redo();
        verify(item(1).name === "Part 007", "redo_rename");
        model.renameSceneItem(part(1), names[0]);
        verify(item(1).name === names[0], "exact_duplicate_name");
        history.undo();
        model.renameSceneItem(part(1), names[1]);
        model.select(part(0));
        model.selectToggle(part(1));
        const owning = fixture.runnerCounts(forwarding).owning;
        model.toggleVisibility(part(0));
        verify(item(0).hidden && item(1).hidden && !item(2).hidden
            && Native.ProjectInfo.scene.visibleModelCount === 2
            && fixture.runnerCounts(forwarding).owning === owning + 1, "hide_entire_selection");
        history.undo();
        verify(!item(0).hidden && !item(1).hidden, "undo_visibility");
        history.redo();
        verify(item(0).hidden && item(1).hidden, "redo_visibility");
        model.select(part(2));
        model.selectToggle(part(0));
        selected([ids[0],ids[2]], "hidden_model_selectable");
        model.toggleVisibility(part(0));
        verify(!item(0).hidden && item(1).hidden && !item(2).hidden,
            "show_selection_preserves_other_hidden_models");
        model.select(part(1));
        model.selectToggle(part(0));
        model.selectToggle(part(2));
        model.selectToggle(part(3));
        model.toggleVisibility(part(1));
        verify(leaves(at([0])).every(row => !row.hidden), "restore_visibility");
        groupRange();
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
