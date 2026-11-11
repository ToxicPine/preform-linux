import QtQml
import LibPreForm.Native 1.0 as Native
import ModelEditUtils 1.0 as Edit
import ModelEditUtils.Native 1.0 as EditNative
import NativeProjectSnapshotFixture 1.0
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectSnapshotFixture fixture: ProjectSnapshotFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property EditNative.TexturingParameters parameters: EditNative.TexturingParameters {}
    property var task
    property var future
    property var currentScene
    property var observed
    property string phase: "load"
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_snapshot_tools",phase,
            code:typeof error === "string" ? error : "qml_exception", observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function projectRows(scene, kinds) {
        const rows = fixture.items(scene);
        observed = rows;
        verify(rows && rows.length === 2, "native_roots");
        for (const row of rows) {
            verify(row.edits.map(edit => edit.kind).join(",") === kinds, "native_edit_types_and_order");
            verify(row.edits.every(edit => String(edit.id).length > 0 && typeof edit.text === "string"), "native_edit_metadata");
        }
        return rows;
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
        verify(task, "native_texture_task");
        task.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished && future.data, "native_texture_result");
                const result = scenes.makeCopy(future.data);
                const rows = projectRows(result, "2,3");
                const renamed = Edit.ModelEditUtilsTaskFactory.qml_renameMeshEditMetadata(
                    result, rows[0].id, String(rows[0].edits[1].id), "Texture κ");
                verify(renamed && fixture.items(renamed)[0].edits[1].text === "Texture κ", "native_custom_edit_name");
                verify(fixture.items(result)[0].edits[1].text !== "Texture κ", "rename_snapshot_preservation");
                Qt.exit(0);
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function hollow() {
        phase = "hollow";
        currentScene = scenes.copyWithModelsSelected(Native.ProjectInfo.scene, Native.ProjectInfo.scene.modelIds);
        future = Edit.ModelEditUtilsTaskFactory.qml_makeFuturePartHollowingResult();
        task = Edit.ModelEditUtilsTaskFactory.qml_makePartHollowingTask(currentScene, future, 1, 1, 0);
        verify(task && future, "native_hollow_task");
        task.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded && future.isFinished && future.data
                    && future.data.succeeded.length === 2 && future.data.failed.length === 0, "native_hollow_result");
                const scene = scenes.makeCopy(future.data.scene);
                projectRows(scene, "2");
                texture(scene);
            } catch (error) { fail(error); }
        });
        task.start();
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(status => {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); hollow(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
