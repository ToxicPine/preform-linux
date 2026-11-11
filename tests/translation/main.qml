import QtQuick
import QtQuick.Window
import Core.Scene 1.0 as Scene
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import NativeTranslationFixture 1.0
import Task 1.0 as Task

Window {
    id: check
    width: 500; height: 650; visible: true
    readonly property var applicationWindow: check
    readonly property var knobs: Native.ProjectInfo.activeKnobs
    readonly property TranslationFixture fixture: TranslationFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Lib.FlyoutTranslateController controller: Lib.FlyoutTranslateController {
        onSceneApplied: function(scene, message) {
            check.lastScene=scene; check.lastMessage=message; ++check.applied;
        }
        onSelectionCentroidChanged: ++check.centroidChanges
        onTranslationLegalChanged: ++check.legalChanges
        onRelativeApplied: ++check.relative
    }
    readonly property Lib.FlyoutTranslateController observer: Lib.FlyoutTranslateController {}
    readonly property Lib.FlyoutTranslateController live: Lib.FlyoutTranslateController { scene: Native.ProjectInfo.scene }
    property var task
    property var lastScene
    property string lastMessage
    property int applied: 0
    property int relative: 0
    property int centroidChanges: 0
    property int legalChanges: 0
    property string phase: "initial"
    property var original
    property var panel
    property var expectedResult
    property var controlValues
    readonly property bool sls: argument("--technology") === "sls"
    readonly property real liftedZ: original ? original[2]+(sls ? 2.5 : 0) : 0
    readonly property Component panelFactory: Component { Scene.TranslateControls { width: 480; showZ: check.sls } }

    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"translation",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            applied,relative,centroidChanges,legalChanges,
            centroid:components(controller.selectionCentroid),expected:original,
            resultCentroid:components(observer.selectionCentroid),expectedResult,controlValues}));
        Qt.exit(1);
    }
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function components(vector) { return [vector.x,vector.y,vector.z]; }
    function close(actual, expected, tolerance=0.001) { return actual.every((value,index)=>Math.abs(value-expected[index]) < tolerance); }
    function result(expected, code) {
        expectedResult=expected;
        verify(lastScene && lastMessage.length > 0, code+"_result");
        observer.scene=lastScene;
        verify(close(components(observer.selectionCentroid),expected), code+"_geometry");
    }
    function loaded() {
        phase="centroid";
        const raw=JSON.parse(argument("--expected-center"));
        const correction=fixture.correction(Native.ProjectInfo.scene);
        verify(correction.x > 0 && correction.y > 0 && correction.z > 0, "scene_correction");
        // XY compensation scales around each model's center. Z compensation
        // scales about the build platform, changing the displayed height.
        original=[raw[0],raw[1],raw[2]*correction.z];
        const all=scenes.copyWithModelsSelected(Native.ProjectInfo.scene,Native.ProjectInfo.scene.modelIds);
        verify(all && all.visibleSelectedModelCount === 2, "fixture_selection");
        controller.scene=all;
        verify(close(components(controller.selectionCentroid),original), "mean_of_model_centers");
        verify(controller.translationLegal === (all.modelManipulationAvailability(2) === 0), "native_legality");
        const changes=centroidChanges, legal=legalChanges;
        controller.scene=scenes.makeCopy(all);
        verify(centroidChanges === changes && legalChanges === legal, "equal_inputs_are_silent");
        controller.applyRelative(Lib.FlyoutTranslateController.X, 1);
        verify(applied === 0 && relative === 0, "missing_api_is_silent");
        controller.api=Lib.Api;
        verify(controller.api === null && controller.scene === null, "input_only_getters");
        controller.api=null; controller.scene=null;
        verify(close(components(controller.selectionCentroid),original), "null_scene_is_ignored");

        phase="absolute";
        controller.applyAbsolute(Lib.FlyoutTranslateController.X,5.125);
        result([5.125,original[1],original[2]], "absolute");
        verify(applied === 1 && relative === 0 && close(components(controller.selectionCentroid),original), "immutable_source");
        controller.scene=lastScene;
        phase="relative";
        controller.applyRelative(Lib.FlyoutTranslateController.Y,-7.25);
        result([5.125,original[1]-7.25,original[2]], "relative");
        verify(applied === 2 && relative === 1, "relative_notification");
        controller.scene=lastScene;
        phase="center";
        controller.centerXY();
        result([0,0,original[2]], "center");
        controller.scene=lastScene;
        controller.applyRelative(999,20);
        result([0,0,original[2]], "unknown_axis_zero_delta");
        verify(applied === 4 && relative === 2, "zero_delta_success");
        const centered=lastScene;
        phase="clamping";
        controller.applyAbsolute(Lib.FlyoutTranslateController.X,55.125);
        observer.scene=lastScene;
        verify(observer.selectionCentroid.x < 55.125 && lastScene.allVisibleModelsAreInBuildVolume, "native_build_volume_clamping");
        const boundary=components(observer.selectionCentroid);
        controller.applyAbsolute(Lib.FlyoutTranslateController.X,99999);
        observer.scene=lastScene;
        verify(lastScene.allVisibleModelsAreInBuildVolume
            && close(components(observer.selectionCentroid),boundary), "extreme_request_preserves_valid_boundary");
        phase="snapshot_lifetime";
        const temporary=scenes.makeCopy(centered);
        controller.scene=temporary;
        verify(fixture.disposeObject(temporary), "dispose_scene_wrapper");
        controller.applyRelative(Lib.FlyoutTranslateController.Z,2.5);
        result([0,0,liftedZ], "retained_snapshot");
        const moved=lastScene;
        const empty=scenes.copyWithModelsSelected(moved,[]);
        controller.scene=empty;
        verify(close(components(controller.selectionCentroid),[0,0,0])
            && controller.translationLegal === (empty.modelManipulationAvailability(2) === 0), "empty_selection_inputs");
        const before=applied, relativeBefore=relative;
        controller.applyRelative(Lib.FlyoutTranslateController.X,10);
        verify(applied === before && relative === relativeBefore, "empty_selection_no_op");

        phase="history";
        const previous=components(live.selectionCentroid);
        Lib.AppState.commands.pushToActiveBuildVolume(moved,lastMessage);
        verify(close(components(live.selectionCentroid),[0,0,liftedZ]), "push_native_history");
        Lib.AppState.commandHistory.undo();
        verify(close(components(live.selectionCentroid),previous), "undo");
        Lib.AppState.commandHistory.redo();
        verify(close(components(live.selectionCentroid),[0,0,liftedZ]), "redo");
        phase="original_controls";
        panel=panelFactory.createObject(check.contentItem);
        verify(panel, "original_panel");
        settle.start();
    }
    Timer {
        id:settle; interval:300
        onTriggered: {
            try {
                const x=fixture.find(panel,"_translateXSpinBox");
                const y=fixture.find(panel,"_translateYSpinBox");
                const z=fixture.find(panel,"_translateZSpinBox");
                const mode=fixture.find(panel,"_translateModeTabBar");
                verify(x && y && z && mode && x.enabled && y.enabled && z.enabled, "original_enabled_controls");
                controlValues=[x.value,y.value,z.value];
                verify(z.visible === check.sls && x.decimals === 2 && y.decimals === 2
                    && close(controlValues,[0,0,liftedZ],0.0051), "original_absolute_values");
                x.value=12.5; x.valueModified();
                verify(close(components(live.selectionCentroid),[12.5,0,liftedZ]), "original_absolute_edit");
                mode.currentIndex=1;
                y.value=-4.25; y.valueModified();
                verify(close(components(live.selectionCentroid),[12.5,-4.25,liftedZ])
                    && x.value === 0 && y.value === 0 && z.value === 0, "original_relative_edit_and_reset");
                Lib.AppState.commandHistory.undo();
                verify(close(components(live.selectionCentroid),[12.5,0,liftedZ]), "original_edit_undo");
                Lib.AppState.commandHistory.redo();
                verify(close(components(live.selectionCentroid),[12.5,-4.25,liftedZ]), "original_edit_redo");
                Qt.exit(0);
            } catch(error) { fail(error); }
        }
    }
    Component.onCompleted: {
        try {
            verify(close(components(controller.selectionCentroid),[0,0,0]), "initial_centroid");
            controller.applyRelative(Lib.FlyoutTranslateController.X,1);
            verify(applied === 0 && relative === 0, "missing_inputs_are_silent");
            verify(fixture.save(controller,argument("--test-root")+"controller.json"), "contract");
            phase="load";
            task=loader.createTask(argument("--source-url"));
            task.returning.connect(status=>{
                try { verify(status===Task.I_Task.Succeeded && loader.applyResult(), "load"); loaded(); }
                catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
    Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
