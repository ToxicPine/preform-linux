import QtQuick
import QtQuick.Window
import AutoLayout 1.0 as Layout
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import NativeLayoutFixture 1.0

Window {
    id: check
    width: 560
    height: 900
    visible: true
    readonly property var applicationWindow: check
    readonly property var knobs: Native.ProjectInfo.activeKnobs
    readonly property var g_cameraManager: Native.CameraManager
    readonly property Lib.FileWatcher g_fileWatcher: Lib.FileWatcher {}
    readonly property LayoutFixture fixture: LayoutFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property var tracker: Native.AutoLayoutOptionsTracker
    readonly property var options: tracker.options
    readonly property var info: Native.ProjectInfo
    readonly property var commands: Native.ProjectCommands
    readonly property var history: Lib.AppState.commandHistory
    readonly property bool sls: argument("--technology") === "sls"
    property var task
    property var futureScene
    property var futureError
    property var panel
    property var originalBoxes
    property var packedBoxes
    property var observed
    property var notifications: []
    property int changed: 0
    property int modified: 0
    property bool alternate: false
    property string phase: "initial"
    function argument(name) { const args = Qt.application.arguments; return args[args.indexOf(name) + 1]; }
    function verify(value, code) { if (!value) throw code; }
    function near(a, b) { return Math.abs(a - b) < 0.0001; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"auto_layout",phase:phase,code:typeof error === "string" ? error : "qml_exception",line:typeof error === "string" ? 0 : error.lineNumber || 0,observed:observed,taskStatus:task ? task.returnStatus : -1,sceneReady:futureScene ? futureScene.isFinished : false,errorReady:futureError ? futureError.isFinished : false,hasError:futureError && futureError.isFinished ? Boolean(futureError.data) : false}));
        Qt.exit(1);
    }
    function snapshot() {
        return {modelSpacing:options.modelSpacing,distanceFromWall:options.distanceFromWall,allowIntersectingSupports:options.allowIntersectingSupports,lockModelRotation:options.lockModelRotation,optimizeForBP2:options.optimizeForBP2,packingMode:options.packingMode};
    }
    function verifyMaterial() {
        const material = knobs.autoLayout;
        const limits = material.packing3dModelSpacingMinMax_mm;
        verify(near(options.modelSpacing, material.packing3dDefaultModelSpacing_mm) && near(options.distanceFromWall, material.packing3dDistanceFromWall_mm), "material_defaults");
        if (limits.length === 2) verify(near(tracker.modelSpacingMin, limits[0]) && near(tracker.modelSpacingMax, limits[1]), "material_limits");
        verify(tracker.distanceFromWallMin === 0 && tracker.distanceFromWallMax === 50, "wall_limits");
        verify(!tracker.isModified, "unmodified_defaults");
    }
    function materialReady() {
        const material = knobs.autoLayout;
        return !tracker.isModified && near(options.modelSpacing,material.packing3dDefaultModelSpacing_mm) && near(options.distanceFromWall,material.packing3dDistanceFromWall_mm);
    }
    function semantics() {
        verify(Lib.AppState.autoLayoutOptionsTracker === tracker && tracker.options === options, "stable_app_state_options");
        verifyMaterial();
        const baseline = snapshot();
        options.changed.connect(function() { ++changed; notifications.push("changed"); });
        tracker.isModifiedChanged.connect(function() { ++modified; notifications.push("modified"); });
        tracker.defaultsChanged.connect(function() { notifications.push("defaults"); });
        for (const item of [["modelSpacing",-3.25],["distanceFromWall",100.5],["allowIntersectingSupports",true],["lockModelRotation",true],["optimizeForBP2",true],["packingMode",123]]) {
            options[item[0]] = item[1];
            verify(options[item[0]] === item[1] && tracker.isModified, "setter_and_modified");
            const count = changed;
            options[item[0]] = item[1];
            verify(changed === count, "same_value_silent");
        }
        verify(changed === 6 && modified === 6, "per_field_notifications");
        tracker.qml_reset();
        verify(JSON.stringify(snapshot()) === JSON.stringify(baseline) && !tracker.isModified && changed === 7 && modified === 7, "atomic_reset");
        tracker.qml_reset();
        verify(changed === 7, "reset_noop");
        options.modelSpacing = NaN;
        const count = changed;
        options.allowIntersectingSupports = options.allowIntersectingSupports;
        verify(changed === count, "unchanged_field_with_nan");
        options.modelSpacing = NaN;
        verify(changed === count + 1 && tracker.isModified, "nan_comparison");
        tracker.qml_reset();
        options.modelSpacing = baseline.modelSpacing + 1;
        tracker.qml_setBp2Optimized(false);
        verify(options.modelSpacing === baseline.modelSpacing + 1, "same_bp2_preserves_edits");
        notifications = [];
        tracker.qml_setBp2Optimized(true);
        verify(options.allowIntersectingSupports && options.optimizeForBP2 && !options.lockModelRotation && options.packingMode === 0 && !tracker.isModified, "bp2_defaults");
        verify(JSON.stringify(notifications) === JSON.stringify(["defaults","modified","modified","changed"]), "bp2_notification_order");
        options.lockModelRotation = true;
        tracker.qml_reset();
        verify(!options.lockModelRotation && options.allowIntersectingSupports && options.optimizeForBP2, "bp2_reset");
        tracker.qml_setBp2Optimized(false);
        verify(!options.allowIntersectingSupports && !options.optimizeForBP2 && !tracker.isModified, "ordinary_defaults");
    }
    function boxes(scene) { return scene.modelIds.map(function(id) { return Layout.AutoLayoutTaskFactory.getModelBoundingBox(scene, String(id)); }); }
    function clustered() {
        for (const id of info.scene.modelIds) {
            const box = Layout.AutoLayoutTaskFactory.getModelBoundingBox(info.scene, String(id));
            commands.oneOff_setSelectedModels([id]);
            commands.translateSelectedModels(Qt.vector3d(-(box.xMin + box.xMax) / 2, -(box.yMin + box.yMax) / 2, 0));
        }
        commands.oneOff_selectAllModels();
    }
    function load() {
        phase = "load";
        task = loader.createTask(argument("--source-url"));
        task.returning.connect(function(status) {
            try {
                verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_scene");
                verify(info.scene.modelCount === 3, "fixture_models");
                phase = "load_sync";
                sync.start();
            } catch (error) { fail(error); }
        });
        task.start();
    }
    function loaded() {
        verifyMaterial();
        clustered();
        originalBoxes = boxes(info.scene);
        const component = Qt.createComponent(sls ? "qrc:/lib/SLS/UI/qml/SLSLayoutToolContents.qml" : "qrc:/lib/SLA/UI/qml/SLALayoutToolContents.qml", Component.PreferSynchronous);
        verify(component.status === Component.Ready, "original_panel_component");
        panel = component.createObject(check.contentItem, {width:540,height:880,visible:true});
        verify(panel, "original_panel");
        settle.start();
    }
    function layout() {
        phase = "controls";
        tracker.qml_reset();
        const spacing = fixture.child(panel, "_modelSpacingOptionSpinBox");
        const margin = fixture.child(panel, "_distanceFromWallOptionSpinBox");
        verify(spacing && margin, "original_spacing_controls");
        spacing.value = 4;
        spacing.valueModified();
        margin.value = 7;
        margin.valueModified();
        verify(options.modelSpacing === 4 && options.distanceFromWall === 7 && tracker.isModified, "controls_edit_tracker");
        tracker.qml_reset();
        verify(near(spacing.value, options.modelSpacing) && near(margin.value, options.distanceFromWall), "controls_track_reset");
        if (sls) {
            const packing = fixture.child(panel,"_packingModeComboBox");
            verify(packing && packing.currentIndex === 0, "original_packing_strategy");
            packing.activated(1);
            verify(options.packingMode === Layout.AutoLayoutTaskFactory.PackingMode_VolumeBased && packing.currentIndex === 1, "packing_strategy_edits_tracker");
            tracker.qml_reset();
            verify(packing.currentIndex === 0, "packing_strategy_tracks_reset");
        }
        options.modelSpacing = 4;
        options.distanceFromWall = 7;
        options.lockModelRotation = true;
        options.packingMode = sls && !alternate ? Layout.AutoLayoutTaskFactory.PackingMode_VolumeBased : 0;
        history.clear();
        phase = "layout";
        futureScene = scenes.makeFutureScene();
        futureError = Task.FuturePrimitiveFactory.makeFutureQString();
        if (sls) task = Layout.AutoLayoutTaskFactory.qml_make3DPackingTask(info.scene,futureScene,futureError,options.modelSpacing,options.distanceFromWall,options.packingMode,knobs.autoLayout);
        else {
            const create = alternate ? Layout.AutoLayoutTaskFactory.qml_makeAutoLayoutWithParkingTask : Layout.AutoLayoutTaskFactory.qml_makeAutoLayoutTask;
            task = create(info.scene,futureScene,futureError,Layout.AutoLayoutTaskFactory.SNAP_CENTER,info.scene.algoPrintModelIds,options.modelSpacing,options.distanceFromWall,options.allowIntersectingSupports,options.lockModelRotation,options.optimizeForBP2,knobs.autoLayout);
        }
        verify(task, "native_task");
        task.returning.connect(finished);
        task.start();
    }
    function finished(status) {
        try {
            phase = "result";
            // SLA only completes the error future on failure. A successful
            // scene must be ready; an untouched error future is healthy.
            verify(status === Task.I_Task.Succeeded && futureScene.isFinished && (!futureError.isFinished || !futureError.data), "native_task_success");
            const result = futureScene.data;
            verify(result.modelCount === 3 && result.allVisibleModelsAreInBuildVolume, "models_fit_after_layout");
            packedBoxes = boxes(result);
            observed = packedBoxes;
            verify(JSON.stringify(packedBoxes) !== JSON.stringify(originalBoxes), "layout_moved_models");
            for (let i = 0; i < packedBoxes.length; ++i) for (let j = i + 1; j < packedBoxes.length; ++j) {
                const a = packedBoxes[i], b = packedBoxes[j];
                const gaps = [a.xMin-b.xMax,b.xMin-a.xMax,a.yMin-b.yMax,b.yMin-a.yMax];
                if (sls) gaps.push(a.zMin-b.zMax,b.zMin-a.zMax);
                verify(Math.max.apply(Math,gaps) >= 3.95, "native_spacing_respected");
            }
            verify(JSON.stringify(boxes(info.scene)) === JSON.stringify(originalBoxes), "source_scene_immutable");
            verify(project.pushScene(scenes.makeCopy(result), "Layout fixture") && history.canUndo, "commit_layout");
            verify(JSON.stringify(boxes(info.scene)) === JSON.stringify(packedBoxes), "committed_layout");
            history.undo();
            verify(JSON.stringify(boxes(info.scene)) === JSON.stringify(originalBoxes), "layout_undo");
            history.redo();
            verify(JSON.stringify(boxes(info.scene)) === JSON.stringify(packedBoxes), "layout_redo");
            if (!alternate) {
                alternate = true;
                clustered();
                originalBoxes = boxes(info.scene);
                settle.start();
                return;
            }
            panel.destroy();
            panel = null;
            options.modelSpacing = 123;
            const replacement = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.05});
            commands.changeActivePrintSettingWithAutoPrinterSelection(replacement);
            phase = "material_sync";
            sync.ticks = 0;
            sync.start();
        } catch (error) { fail(error); }
    }
    Component.onCompleted: {
        try {
            const root = argument("--test-root");
            verify(fixture.save(tracker,root+"tracker.json") && fixture.save(options,root+"options.json") && fixture.save(Layout.AutoLayoutTaskFactory,root+"factory.json"), "save_contracts");
            semantics();
            load();
        } catch (error) { fail(error); }
    }
    Timer { id:settle; interval:300; onTriggered:{ try { layout(); } catch(error) { fail(error); } } }
    Timer {
        id: sync
        interval: 25
        repeat: true
        property int ticks: 0
        onTriggered: {
            try {
                if (!materialReady()) {
                    if (++ticks > 500) { stop(); observed=snapshot(); fail("material_sync_timeout"); }
                    return;
                }
                stop();
                verifyMaterial();
                if (phase === "load_sync") loaded();
                else if (phase === "material_sync") {
                    options.modelSpacing = 123;
                    history.undo();
                    phase = "restore_sync";
                    ticks = 0;
                    start();
                } else Qt.exit(0);
            } catch(error) { fail(error); }
        }
    }
    Timer { interval:180000; running:true; onTriggered:fail("deadline") }
}
