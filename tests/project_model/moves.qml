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
    readonly property Native.ProjectItemModel foreign: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var task
    property var runner
    property var observed
    property string phase: "load"
    property int moveSignals: 0
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok,code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_model_moves",phase,
            code:typeof error === "string" ? error : "qml_exception",observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function at(path) { return fixture.at(model,path); }
    function data(index) { return model.data(index,258); }
    function id(index) { return String(data(index).modelId); }
    function locate(parent,wanted) {
        for (let row=0;row<model.rowCount(parent);++row) {
            const index=model.index(row,0,parent);
            if (id(index) === String(wanted)) return index;
            const child=locate(index,wanted);
            if (child) return child;
        }
        return null;
    }
    function find(wanted,volume=0) {
        const index=locate(at([volume]),wanted);
        if (!index) observed={wanted:String(wanted),volume,rows:dump(at([volume]))};
        verify(index !== null,"missing_model");
        return index;
    }
    function dump(parent) {
        let result=[];
        for (let row=0;row<model.rowCount(parent);++row) {
            const index=model.index(row,0,parent),value=data(index);
            result.push({id:String(value.modelId),name:value.name,type:value.type,children:dump(index)});
        }
        return result;
    }
    function partIds(volume) {
        function visit(rows) {
            let result=[];
            for (const row of rows) result=result.concat(row.type === 0 ? [row.id] : visit(row.children));
            return result;
        }
        return visit(dump(at([volume])));
    }
    function addedParts(volume,before) { return partIds(volume).filter(value=>!before.includes(value)); }
    function parentId(wanted,volume=0) {
        const parent=model.parent(find(wanted,volume));
        return model.data(parent,257) === 0 ? null : id(parent);
    }
    function parts(parent) {
        let count=0;
        for (let row=0;row<model.rowCount(parent);++row) {
            const index=model.index(row,0,parent);
            const value=data(index);
            if (value.type === 0) ++count;
            else count+=parts(index);
        }
        return count;
    }
    function counts(left,right,code) {
        observed={left:parts(at([0])),right:parts(at([1])),events:fixture.events()};
        verify(observed.left === left && observed.right === right,code);
        verify(fixture.check(model) === "ok" && observed.events.resets === 0,code+"_indexes");
    }
    function owning() { return fixture.runnerCounts(runner).owning; }
    function basic(ids) {
        phase="same_volume";
        const history=Native.CommandHistory;
        model.moveCountChanged.connect(()=>++moveSignals);
        model.beginItemMove(at([0]));
        model.beginItemMove(at([99]));
        model.beginItemMove(fixture.at(foreign,[0,0]));
        verify(model.moveCount === 0 && !model.isMovingGroup && moveSignals === 0,
            "invalid_drag_sources");
        model.select(find(ids[0]));
        model.selectToggle(find(ids[1]));
        model.beginItemMove(find(ids[0]));
        verify(model.moveCount === 2 && !model.isMovingGroup && moveSignals === 1,"selected_drag_set");
        const selection=Array.from(Native.ProjectInfo.scene.selectedModelIds,String).sort().join(",");
        model.beginItemMove(find(ids[3]));
        verify(model.moveCount === 1 && !model.isMovingGroup && moveSignals === 2
            && Array.from(Native.ProjectInfo.scene.selectedModelIds,String).sort().join(",") === selection,
            "unselected_drag_does_not_change_selection");
        const before=owning();
        model.endItemMove(at([99]));
        model.endItemMove(fixture.at(foreign,[0,0]));
        model.endItemMove(at([0]));
        model.endItemMove(find(ids[2]));
        verify(owning() === before,"root_to_root_ignored");
        verify(fixture.group(runner,Native.ProjectInfo,ids.slice(0,2).map(value=>fixture.uuid(value)),"Pair"),
            "create_group");
        const group=id(model.parent(find(ids[0])));
        model.select(find(ids[2]));
        model.beginItemMove(find(ids[3]));
        const grouped=owning();
        model.endItemMove(find(group));
        verify(parentId(ids[3]) === group && data(find(group)).numChildren === 3
            && owning() === grouped+1,"drop_part_into_group");
        history.undo();
        verify(parentId(ids[3]) === null && data(find(group)).numChildren === 2,"undo_regroup");
        history.redo();
        verify(parentId(ids[3]) === group,"redo_regroup");
        history.undo();
        model.beginItemMove(find(ids[0]));
        const same=owning();
        model.endItemMove(find(ids[1]));
        verify(owning() === same,"drop_on_same_parent_ignored");
        model.endItemMove(find(ids[2]));
        verify(parentId(ids[0]) === null && owning() === same+1,"drop_child_at_root");
        history.undo();
        verify(parentId(ids[0]) === group,"undo_ungroup");
        model.beginItemMove(find(group));
        verify(model.moveCount === 3 && model.isMovingGroup,"group_drag_includes_descendants");
        const whole=owning();
        model.endItemMove(at([0]));
        verify(owning() === whole,"whole_group_same_volume_ignored");
        return group;
    }
    function across(ids,group) {
        phase="cross_volume";
        const history=Native.CommandHistory;
        verify(commands.duplicateBuildVolume(0) === 1,"duplicate_volume");
        commands.switchToBuildVolume(0);
        let targetGroup=null;
        for (let row=0;row<model.rowCount(at([1]));++row) {
            const index=model.index(row,0,at([1]));
            if (data(index).type === 1) targetGroup=id(index);
        }
        verify(targetGroup !== null,"destination_group");
        fixture.observe(model);
        counts(4,4,"initial_volumes");
        const destinationParts=partIds(1);
        model.select(find(ids[2]));
        model.beginItemMove(find(ids[3]));
        const before=owning(), signals=moveSignals;
        model.endItemMove(find(targetGroup,1));
        counts(3,5,"cross_volume_part");
        let transferred=addedParts(1,destinationParts);
        verify(transferred.length === 1 && data(find(transferred[0],1)).name === "Part D"
            && parentId(transferred[0],1) === targetGroup && owning() === before+2,
            "cross_volume_regroup_two_commands");
        verify(model.moveCount === 0 && moveSignals > signals,"consumed_drag_notifies");
        history.undo();
        counts(3,5,"undo_destination_regroup");
        verify(parentId(transferred[0],1) === null,"undo_regroup_retains_destination");
        history.undo();
        counts(4,4,"undo_cross_volume_move");
        history.redo();
        history.redo();
        transferred=addedParts(1,destinationParts);
        verify(transferred.length === 1 && parentId(transferred[0],1) === targetGroup,"redo_cross_volume_group");
        history.undo();
        history.undo();
        model.beginItemMove(find(group));
        const whole=owning();
        model.endItemMove(find(targetGroup,1));
        counts(2,6,"cross_volume_whole_group");
        transferred=addedParts(1,destinationParts);
        const movedGroup=transferred.length === 2 ? parentId(transferred[0],1) : null;
        verify(movedGroup !== null && movedGroup !== targetGroup && parentId(movedGroup,1) === null
            && parentId(transferred[1],1) === movedGroup
            && owning() === whole+1,"whole_group_stays_at_root");
        history.undo();
        counts(4,4,"undo_whole_group");
        commands.switchToBuildVolume(0);
        model.select(find(ids[2]));
        model.selectToggle(find(ids[3]));
        model.beginItemMove(find(ids[2]));
        observed={count:model.moveCount,group:model.isMovingGroup,active:Native.ProjectInfo.activeBuildVolumeIndex};
        verify(model.moveCount === 2 && !model.isMovingGroup,"multi_part_drag");
        model.renameSceneItem(find(ids[2]),"Z renamed during drag");
        model.endItemMove(at([1]));
        counts(2,6,"persistent_drag_source_after_rename");
        transferred=addedParts(1,destinationParts);
        verify(transferred.length === 2 && transferred.every(value=>parentId(value,1) === null)
            && transferred.some(value=>data(find(value,1)).name === "Z renamed during drag"),
            "selected_parts_move_together");
        history.undo();
        counts(4,4,"undo_multi_part_move");
        history.undo();
        commands.switchToBuildVolume(0);
        let inactive=null;
        for (let row=0;row<model.rowCount(at([1]));++row) {
            const index=model.index(row,0,at([1]));
            if (data(index).type === 0) inactive=id(index);
        }
        verify(inactive !== null,"inactive_part");
        model.beginItemMove(find(inactive,1));
        verify(model.moveCount === 1,"inactive_drag_ignores_active_selection");
        model.endItemMove(at([0]));
        counts(5,3,"inactive_volume_move");
        history.undo();
        counts(4,4,"undo_inactive_volume_move");
        model.beginItemMove(find(ids[2]));
        const index=find(ids[2]), stale=owning();
        verify(fixture.removeRows(model,model.parent(index),index.row,1),"remove_drag_source_cache");
        model.endItemMove(at([1]));
        verify(owning() === stale,"deleted_drag_source_ignored");
        model.handleBuildVolumeModified(0);
        counts(4,4,"refresh_after_source_removal");
        model.beginItemMove(find(ids[3]));
        model.projectInfoProvider=null;
        verify(model.moveCount === 0 && !model.isMovingGroup,"provider_replacement_clears_drag");
        model.projectInfoProvider=Native.ProjectInfo;
        verify(fixture.check(model) === "ok","restored_provider");
        Qt.exit(0);
    }
    function loaded() {
        const ids=[0,1,2,3].map(row=>id(at([0,row])));
        verify(commands.pushScene(scenes.copyWithModelsSelected(Native.ProjectInfo.scene,[]),
            "Clear selection"),"clear_selection");
        runner=fixture.forwardRunner(Native.CommandHistory);
        verify(runner,"configured_runner");
        model.commandRunner=runner;
        Native.CommandHistory.clear();
        const group=basic(ids);
        across(ids,group);
    }
    Component.onCompleted: {
        try {
            task=loader.createTask(argument("--source-url"));
            task.returning.connect(status=>{
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(),"load"); loaded(); }
                catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
