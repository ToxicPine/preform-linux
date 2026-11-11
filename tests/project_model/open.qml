import QtQml
import LibPreForm.Native 1.0 as Native
import NativeProjectModelFixture 1.0
import NativeModelsListFixture 1.0
import FeatureFlags 1.0 as Flags
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectModelFixture fixture: ProjectModelFixture {}
    readonly property ModelsListFixture editor: ModelsListFixture {}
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
    readonly property bool hole: argument("--technology") === "open_hole"
    property var controller
    property var task
    property var future
    property var source
    property var observed
    property var beforeCamera
    property var partId
    property var editId
    property string phase: "load"
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok,code) { if (!ok) throw code; }
    function at(path) { return fixture.at(model,path); }
    function data(path) { return model.data(at(path),258); }
    function selection() { return Array.from(editor.editSelection(Native.ProjectInfo,controller),String); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_model_open",hole,phase,
            code:typeof error === "string" ? error : "qml_exception",observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function enter() {
        if (hole) controller.qml_enterHoleDrillingMode(source);
        else controller.qml_enterMeshLabelMode(source);
        controller.setIsEditingEnabled(true);
        verify(controller.isActive,"native_edit_session");
    }
    function loaded() {
        partId=data([0,0]).modelId;
        verify(model.rowCount(at([0,0])) === 0,"no_interactive_edits_in_rest_geometry");
        controller=editor.createController(Native.ProjectInfo);
        verify(controller,"native_controller");
        model.meshEditModeController=controller;
        source=scenes.copyWithModelsSelected(Native.ProjectInfo.scene,[]);
        enter();
        phase="preview";
        verify(hole ? editor.previewHole(Native.ProjectInfo,controller,source,partId)
                    : editor.previewLabel(Native.ProjectInfo,controller,source,partId,"Tree label λ"),
            "native_preview");
        preview.start();
    }
    function apply() {
        phase="apply";
        future=scenes.makeFutureScene();
        task=controller.qml_makeApplyMeshEditsTask(future);
        verify(task,"native_apply_task");
        task.returning.connect(status=>{
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished && future.data,"native_apply_result");
                const applied=scenes.makeCopy(future.data);
                const rows=editor.treeItems(applied);
                observed=rows;
                verify(rows.length === 1 && rows[0].edits.length === 1
                    && rows[0].edits[0].kind === (hole ? 1 : 0),"native_saved_edit");
                controller.qml_exitMeshEditMode();
                verify(commands.pushScene(applied,"Apply edit"),"commit_native_edit");
                reopen();
            } catch(error) { fail(error); }
        });
        task.start();
    }
    function reopen() {
        phase="reopen";
        verify(model.rowCount(at([0,0])) === 1 && fixture.check(model) === "ok","tree_edit_row");
        const edit=data([0,0,0]);
        editId=edit.editId;
        verify(edit.kind === (hole ? 1 : 0) && String(edit.modelId) === String(partId)
            && edit.text === (hole ? "Hole" : "Tree label λ"),"original_edit_display");
        model.openEdit(at([0,0,0]));
        verify(!controller.isActive && selection().length === 0,"inactive_open_does_not_enter_mode");
        source=scenes.copyWithModelsSelected(Native.ProjectInfo.scene,[]);
        enter();
        verify(selection().length === 0,"reentered_without_selection");
        controller.setIsEditingEnabled(false);
        model.openEdit(at([0,0,0]));
        verify(selection().length === 0,"disabled_open_ignored");
        controller.setIsEditingEnabled(true);
        model.openEdit(at([0]));
        model.openEdit(at([0,0]));
        model.openEdit(at([99]));
        model.openEdit(fixture.at(foreign,[0,0,0]));
        verify(selection().length === 0,"non_edit_and_foreign_indexes_ignored");
        Native.CommandHistory.clear();
        fixture.observe(model);
        model.openEdit(at([0,0,0]));
        phase="select";
        selected.start();
    }
    readonly property Timer preview: Timer {
        interval:250; repeat:true
        property int ticks:0
        onTriggered: {
            try {
                if (!(check.hole ? check.editor.acceptHole(Native.ProjectInfo,check.controller)
                                 : check.editor.acceptLabel(Native.ProjectInfo,check.controller))) {
                    check.observed=check.hole ? null : check.editor.labelState(Native.ProjectInfo,check.controller);
                    if (++ticks > 120) check.fail("native_preview_timeout");
                    return;
                }
                stop();
                check.apply();
            } catch(error) { check.fail(error); }
        }
    }
    readonly property Timer selected: Timer {
        interval:25; repeat:true
        property int ticks:0
        onTriggered: {
            try {
                const ids=check.selection();
                check.observed=ids;
                if (ids.length !== 2) {
                    if (++ticks > 120) check.fail("native_selection_timeout");
                    return;
                }
                stop();
                check.verify(ids[0] === String(check.partId) && ids[1] === String(check.editId),"native_modifier_selected");
                check.verify(!Native.CommandHistory.canUndo && check.fixture.events().changes === 0,
                    "opening_does_not_mutate_project");
                check.model.cameraManager=Native.CameraManager;
                check.beforeCamera=check.editor.cameraState(Native.CameraManager);
                check.model.openEdit(check.at([0,0,0]));
                check.phase="camera";
                camera.start();
            } catch(error) { check.fail(error); }
        }
    }
    readonly property Timer camera: Timer {
        interval:1000
        onTriggered: {
            try {
                const state=check.editor.cameraState(Native.CameraManager);
                check.observed={before:check.beforeCamera,after:state};
                check.verify(state.length === 8 && state.every(Number.isFinite)
                    && JSON.stringify(state) !== JSON.stringify(check.beforeCamera),"native_camera_focus");
                check.verify(check.selection().join(",") === [String(check.partId),String(check.editId)].join(",")
                    && !Native.CommandHistory.canUndo && check.fixture.events().changes === 0,
                    "repeat_open_preserves_project_and_selection");
                check.controller.qml_exitMeshEditMode();
                check.model.openEdit(check.at([0,0,0]));
                check.verify(!check.controller.isActive && check.fixture.check(check.model) === "ok",
                    "post_exit_open_ignored");
                check.model.meshEditModeController=null;
                check.verify(check.editor.releaseController(check.controller),"native_controller_lifetime");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
    Component.onCompleted: {
        try {
            Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree",true);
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
