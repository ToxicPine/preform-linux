import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import NativeModelsListFixture 1.0

Window {
    id: check
    width: 480
    height: 600
    visible: true
    readonly property var applicationWindow: check
    readonly property var g_cameraManager: Native.CameraManager
    readonly property Lib.FileWatcher g_fileWatcher: Lib.FileWatcher {}
    readonly property ModelsListFixture fixture: ModelsListFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var controller
    property var panel
    property var task
    readonly property Component panelFactory: Component {
        UI.ModelsListView {
            width: 460
            height: 500
            maxHeight: 500
            renameModelAction: UI.ModelRenameAction {}
        }
    }
    function fail(code) {
        console.error(JSON.stringify({event:"test_failure", case:"models_list_view", code:typeof code === "string" ? code : "qml_exception", line:code.lineNumber || 0}));
        Qt.exit(1);
    }
    function texts(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        if (item.children) for (const child of item.children) texts(child, result);
    }
    Component.onCompleted: {
        try {
            controller = fixture.createController(Native.ProjectInfo);
            const args=Qt.application.arguments;
            task=loader.createTask(args[args.indexOf("--source-url")+1]);
            task.returning.connect(status=>{
                try {
                    if (status !== Task.I_Task.Succeeded || !loader.applyResult()) throw "load";
                    panel=panelFactory.createObject(check.contentItem, {meshEditModeController: controller});
                    if (!panel) throw "panel_create";
                    settle.start();
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    Timer { id:settle; interval:500; onTriggered:{
        const found=[]; check.texts(check.panel,found);
        if (!found.includes("Cube λ")) { check.fail("model_text"); return; }
        const model = check.fixture.findModel(check.panel);
        const args = Qt.application.arguments;
        const root = args[args.indexOf("--test-root") + 1];
        if (!model || model.rowCount() !== 1 || !check.fixture.saveModel(model, root + "model.json")) {
            check.fail("original_model_binding"); return;
        }
        Qt.exit(0);
    }}
    Timer { interval:60000; running:true; onTriggered:check.fail("deadline") }
}
