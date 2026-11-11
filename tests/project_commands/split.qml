import QtQuick
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property var commands: Native.ProjectCommands
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property var task
    property string phase: "load"
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure", case:"project_commands_split", phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            models:info.scene.modelCount, selected:info.scene.selectedModelCount,
            groups:info.scene.selectedModelGroupIds.length}));
        Qt.exit(1);
    }
    function execute() {
        phase = "guards";
        verify(info.scene.modelCount === 1, "disconnected_mesh_is_one_model");
        commands.oneOff_deselectAllModels();
        history.clear();
        verify(!commands.splitSelectedModelBodies() && !history.canUndo, "empty_selection_noop");
        commands.oneOff_selectAllModels();
        const modelId = info.scene.modelIds[0];
        commands.hideSelectedModels();
        commands.oneOff_setSelectedModels([modelId]);
        history.clear();
        verify(info.scene.selectedModelCount === 1 && info.scene.visibleSelectedModelCount === 0,
            "hidden_selection_fixture");
        verify(!commands.splitSelectedModelBodies() && !history.canUndo, "hidden_selection_noop");
        commands.showAllModels();
        history.clear();
        phase = "split";
        verify(commands.splitSelectedModelBodies(), "split_returns_true");
        verify(info.scene.modelCount === 3 && info.scene.selectedModelGroupIds.length === 1
            && history.canUndo, "split_creates_grouped_bodies");
        history.undo();
        verify(info.scene.modelCount === 1, "split_undo");
        history.redo();
        verify(info.scene.modelCount === 3, "split_redo");
        commands.oneOff_selectAllModels();
        history.clear();
        verify(!commands.splitSelectedModelBodies() && !history.canUndo, "multiple_selection_noop");
        commands.oneOff_setSelectedModels([info.scene.modelIds[0]]);
        verify(!commands.splitSelectedModelBodies() && !history.canUndo, "single_body_noop");
        Qt.exit(0);
    }
    onTriggered: {
        try {
            const args = Qt.application.arguments;
            task = mesh.createTask(args[args.indexOf("--bodies-url") + 1]);
            task.returning.connect(function(status) {
                try {
                    verify(status === Task.I_Task.Succeeded, "mesh_load");
                    commands.pushToActiveBuildVolume(mesh.resultScene(), "Disconnected bodies");
                    execute();
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
}
