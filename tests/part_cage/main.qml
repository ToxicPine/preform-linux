import QtQuick
import QtQuick.Window
import SLS.UI 1.0 as SLS
import PartCage 1.0 as Cage
import AutoLayout 1.0 as Layout
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import NativeCageFixture 1.0
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings

Window {
    id: check
    width: 520
    height: 900
    visible: true
    readonly property var applicationWindow: check
    readonly property var knobs: Native.ProjectInfo.activeKnobs
    readonly property var g_cameraManager: Native.CameraManager
    readonly property Lib.FileWatcher g_fileWatcher: Lib.FileWatcher {}
    readonly property CageFixture fixture: CageFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property var controller: Lib.AppState.partCageController
    property var task
    property var futureScene
    property var futureError
    property var panel
    property string phase: "initial"
    property int providerScenes: 0
    property int providerKnobs: 0
    readonly property Connections providerChanges: Connections {
        target: Native.ProjectInfo
        function onSceneChanged() { ++check.providerScenes; }
        function onActiveKnobsChanged() { ++check.providerKnobs; }
    }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string originalProfileId
    property string replacementProfileId
    property int providerKnobsBefore: 0
    property int sceneChanges: 0
    property int knobsChanges: 0
    readonly property Connections changes: Connections {
        target: check.controller
        function onSceneChanged() { ++check.sceneChanges; }
        function onKnobsChanged() { ++check.knobsChanges; }
    }
    readonly property Component panelFactory: Component {
        SLS.SLSCageToolContents { width:500; height:850; visible:true }
    }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"part_cage",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            machine:Native.ProjectInfo.scene.machineTypeIdString,controllerMachine:controller.scene.machineTypeIdString,
            models:Native.ProjectInfo.scene.modelCount,controllerModels:controller.scene.modelCount,
            taskStatus:task ? task.returnStatus : -1,
            futureReady:futureScene ? futureScene.isFinished : false,
            errorReady:futureError ? futureError.isFinished : false,
            haveError:futureError && futureError.isFinished ? Boolean(futureError.data) : false,
            sceneChanges,knobsChanges,providerScenes,providerKnobs,selected:Native.ProjectInfo.scene.selectedModelCount}));
        Qt.exit(1);
    }
    function synchronized() {
        const current=controller.scene, expected=Native.ProjectInfo.scene;
        return current.machineTypeIdString === expected.machineTypeIdString
            && JSON.stringify(current.modelIds) === JSON.stringify(expected.modelIds)
            && JSON.stringify(controller.knobs.getKeyValuePairs()) === JSON.stringify(Native.ProjectInfo.activeKnobs.autoLayout.getKeyValuePairs());
    }
    function awaitSync(next) { phase=next; sync.ticks=0; sync.start(); }
    function loaded() {
        verify(controller.scene.modelCount === 1 && sceneChanges > 0, "loaded_scene");
        verify(controller.isReadyForCaging, "fixture_selection");
        const box=Layout.AutoLayoutTaskFactory.getModelBoundingBox(controller.scene,String(controller.scene.modelIds[0]));
        verify(box && Object.keys(box).length > 0, "native_layout_call");
        controller.meshLabel="Fixture λ";
        controller.generateMeshLabel=false;
        verify(controller.meshLabel === "Fixture λ" && !controller.generateMeshLabel, "native_user_input");
        panel=panelFactory.createObject(check.contentItem);
        verify(panel, "original_panel");
        settle.start();
    }
    Timer {
        id:sync
        interval:25
        repeat:true
        property int ticks:0
        onTriggered:{
            try {
                if (!synchronized()) {
                    if (++ticks > 200) { stop(); fail("input_notification_timeout"); }
                    return;
                }
                stop();
                if (phase === "loaded") loaded();
                else if (phase === "caged") {
                    verify(controller.scene.visibleModelIdsWithGroupGeometry.length === 1, "cage_scene_sync");
                    Lib.AppState.commandHistory.undo();
                    awaitSync("undo");
                } else if (phase === "undo") {
                    verify(controller.scene.visibleModelIdsWithGroupGeometry.length === 0, "undo_scene_sync");
                    Lib.AppState.commandHistory.redo();
                    awaitSync("redo");
                } else if (phase === "redo") {
                    verify(controller.scene.visibleModelIdsWithGroupGeometry.length === 1, "redo_scene_sync");
                    originalProfileId=String(Native.ProjectInfo.activePrintSetting.id);
                    let machine;
                    for (const candidate of Plugins.Manager.machineTypes) {
                        const identity=resolver.machineIdentifier(candidate);
                        if (identity.machine_type_id === Native.ProjectInfo.activeMachineTypeId && identity.required_capabilities.length === 0) machine=candidate;
                    }
                    verify(machine, "native_machine");
                    const candidates=resolver.availableProfiles(machine);
                    const next=candidates.find(profile=>profile.source === 0 && String(profile.id) !== originalProfileId);
                    verify(next, "replacement_profile");
                    replacementProfileId=String(next.id);
                    const replacement=Settings.Registry.qml_findPrintSetting(next.id);
                    providerKnobsBefore=providerKnobs;
                    verify(project.changePrintSetting(Native.ProjectInfo.activeBuildVolumeIndex,replacement), "change_layout_profile");
                    awaitSync("knobs");
                } else if (phase === "knobs") {
                    verify(String(Native.ProjectInfo.activePrintSetting.id) === replacementProfileId && providerKnobs > providerKnobsBefore, "live_profile_update");
                    Lib.AppState.commandHistory.undo();
                    awaitSync("restore");
                } else {
                    verify(String(Native.ProjectInfo.activePrintSetting.id) === originalProfileId, "live_profile_restore");
                    Qt.exit(0);
                }
            } catch(error) { fail(error); }
        }
    }
    Component.onCompleted: {
        try {
            verify(controller === Native.PartCageController, "app_state_identity");
            verify(synchronized(), "initial_inputs");
            const args=Qt.application.arguments;
            const root=args[args.indexOf("--test-root")+1];
            verify(fixture.save(controller,root+"controller.json")
                && fixture.save(Cage.TaskFactory,root+"cage_factory.json")
                && fixture.save(Layout.AutoLayoutTaskFactory,root+"layout_factory.json"), "contracts");
            phase="load";
            task=loader.createTask(args[args.indexOf("--source-url")+1]);
            task.returning.connect(status=>{
                try {
                    verify(status===Task.I_Task.Succeeded && loader.applyResult(), "load");
                    awaitSync("loaded");
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
    Timer { id:settle; interval:300; onTriggered:{
        try {
            verify(controller.isReadyForCaging, "ready_after_original_controls");
            phase="cage";
            futureScene=scenes.makeFutureScene();
            futureError=Task.FuturePrimitiveFactory.makeFutureQString();
            task=Cage.TaskFactory.qml_makePackAndCreateCageTask(futureScene,futureError,controller,Native.ProjectInfo.activeKnobs.autoLayout);
            verify(task, "native_cage_task");
            task.returning.connect(status=>{
                try {
                    verify(status===Task.I_Task.Succeeded && futureScene.isFinished && !futureError.data, "native_cage_result");
                    verify(project.pushScene(scenes.makeCopy(futureScene.data),"Cage fixture"), "commit_cage");
                    awaitSync("caged");
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }}
    Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
