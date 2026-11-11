import QtQml
import LibPreForm.Native 1.0 as Native
import NativeProjectModelFixture 1.0
import ModelEditUtils 1.0 as Edit
import ModelEditUtils.Native 1.0 as EditNative
import FeatureFlags 1.0 as Flags
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectModelFixture fixture: ProjectModelFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property EditNative.TexturingParameters parameters: EditNative.TexturingParameters {}
    readonly property Native.ProjectItemModel model: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }
    property var task
    property var future
    property var currentScene
    property var retainedData
    property string phase: "load"
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function at(path) { return fixture.at(model, path); }
    function record(path) { return model.data(at(path), 258); }
    function valid(code) { const result=fixture.check(model); verify(result === "ok", code + "_" + result); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_model_edits",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function checkEdits(scene) {
        phase = "rows";
        verify(commands.pushScene(scene, "Texture"), "commit_texture");
        valid("hidden_edits");
        verify(!record([0,0]).hasEdits && model.rowCount(at([0,0])) === 0, "disabled_edit_rows");
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", true);
        valid("shown_edits");
        verify(record([0,0]).hasEdits && model.rowCount(at([0,0])) === 2, "enabled_edit_rows");
        const hollow = record([0,0,0]);
        const texture = record([0,0,1]);
        verify(hollow.kind === 2 && hollow.text === "Hollow" && !hollow.isLast
            && texture.kind === 3 && texture.text === "Texture" && texture.isLast
            && texture.active && !texture.hidden
            && String(texture.modelId) === String(record([0,0]).modelId), "edit_fields");
        const retained = fixture.hold(at([0,0,1]));
        retainedData = texture;
        const selected = String(Native.ProjectInfo.scene.selectedModelIds);
        model.select(at([0,0,1]));
        model.selectToggle(at([0,0,1]));
        model.selectUntil(at([0,0,1]));
        model.renameSceneItem(at([0,0,1]), "Ignored edit");
        model.toggleVisibility(at([0,0,1]));
        model.beginItemMove(at([0,0,1]));
        verify(model.moveCount === 0 && !model.isMovingGroup,"edit_drag_ignored");
        verify(retainedData.text === "Texture"
            && String(Native.ProjectInfo.scene.selectedModelIds) === selected,
            "scene_item_actions_ignore_edit_rows");
        fixture.observe(model);
        const renamed = Edit.ModelEditUtilsTaskFactory.qml_renameMeshEditMetadata(
            Native.ProjectInfo.scene, texture.modelId, String(texture.editId), "Texture κ");
        verify(renamed && commands.pushScene(renamed, "Rename texture"), "rename_edit");
        verify(retainedData.text === "Texture κ" && record([0,0,1]) === retainedData
            && fixture.events().changes === 1 && fixture.events().insertions === 0
            && fixture.events().removals === 0, "bindable_rename_identity");
        fixture.observe(model);
        const removed = Edit.ModelEditUtilsTaskFactory.qml_removeMeshEditById(
            Native.ProjectInfo.scene, hollow.modelId, String(hollow.editId));
        verify(removed && commands.pushScene(removed, "Remove hollow"), "remove_edit");
        valid("removed_edit");
        verify(model.rowCount(at([0,0])) === 1 && record([0,0,0]) === retainedData
            && model.data(fixture.held(retained),258) === retainedData
            && fixture.events().moves === 1 && fixture.events().removals === 1
            && fixture.events().resets === 0, "persistent_edit_reorder");
        Native.CommandHistory.undo();
        valid("undo_edit_removal");
        verify(model.rowCount(at([0,0])) === 2 && record([0,0,1]) === retainedData
            && model.data(fixture.held(retained),258) === retainedData, "persistent_edit_undo");
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", false);
        verify(retainedData === null && model.rowCount(at([0,0])) === 0
            && !record([0,0]).hasEdits, "disabled_edit_lifetime");
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", true);
        valid("reshown_edits");
        verify(record([0,0,1]).text === "Texture κ" && fixture.events().resets === 0,
            "reshown_saved_history");
        Qt.exit(0);
    }
    function texture(scene) {
        phase = "texture";
        currentScene = scene;
        parameters.textureFilename = Qt.resolvedUrl("heightmap.pgm");
        parameters.maxEdgeLength = 1;
        parameters.textureSize = 2;
        parameters.amplitude = 0.2;
        parameters.inset = 0;
        parameters.minZ = -100000;
        parameters.maxZ = 100000;
        parameters.triangleLimit = 200000;
        parameters.skipDownwardFacingTriangles = true;
        parameters.colorBasedSelectionActive = false;
        future = scenes.makeFutureScene();
        task = Edit.ModelEditUtilsTaskFactory.qml_applyTextureToSelectedModels(scene, future, parameters);
        verify(task, "texture_task");
        task.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished && future.data, "texture_result");
                checkEdits(scenes.makeCopy(future.data));
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function hollow() {
        phase = "hollow";
        Flags.DynamicManager.qml_setOverride("preform-flag-meshEditsInModelTree", false);
        currentScene = scenes.copyWithModelsSelected(Native.ProjectInfo.scene, Native.ProjectInfo.scene.modelIds);
        future = Edit.ModelEditUtilsTaskFactory.qml_makeFuturePartHollowingResult();
        task = Edit.ModelEditUtilsTaskFactory.qml_makePartHollowingTask(currentScene, future, 1, 1, 0);
        verify(task && future, "hollow_task");
        task.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished && future.data
                    && future.data.succeeded.length === 2 && future.data.failed.length === 0, "hollow_result");
                texture(scenes.makeCopy(future.data.scene));
            } catch (error) { fail(error); }
        });
        task.start();
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(status => {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); hollow(); }
                catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
