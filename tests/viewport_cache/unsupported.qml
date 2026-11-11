import QtQuick
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Printability 1.0 as Printability
import Neediness 1.0 as Neediness
import Form4.Tasks 1.0 as Form4
import Task 1.0 as Task

Item {
    id: root
    readonly property var controller: Lib.AppState.cacheUpdateController
    readonly property var manager: Lib.AppState.manualSupportModeManager
    readonly property var info: Native.ProjectInfo
    readonly property var commands: Native.ProjectCommands
    readonly property var minima: Printability.MinimaCache
    readonly property var neediness: Neediness.NeedinessCache
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.JobSetupSelectionFactory selectionFactory: Native.JobSetupSelectionFactory {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    property var changedProfile
    property var seamlineOptions
    property bool originalAssignment: false
    property var task
    property string modelId: ""
    property string phase: "initial"
    property int collisionRequests: 0
    property int baselineCollisions: 0
    property int ticks: 0
    property var observed: ({})
    Binding { target: root.minima; property: "scene"; value: root.info.scene }
    Binding { target: root.neediness; property: "scene"; value: root.info.scene }
    Binding { target: root.neediness; property: "deviceTaskFactory"; value: Form4.Form4TaskFactory }
    Binding { target: root.neediness; property: "knobs"; value: root.info.activeKnobs }
    Binding { target: root.neediness; property: "supportSettings"; value: Native.SupportSettingsTracker.supportSettings }
    function verify(value, code) { if (!value) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"viewport_cache_unsupported",code:typeof error==="string" ? error : "qml_exception",line:typeof error==="string" ? 0 : error.lineNumber,phase:phase,observed:observed,minimaStatus:minima.status,needinessStatus:neediness.status,collisions:collisionRequests}));
        Qt.exit(1);
    }
    function argument(name) { const args=Qt.application.arguments;return args[args.indexOf(name)+1]; }
    Component.onCompleted: Qt.callLater(function() {
        try {
            verify(controller !== null && manager !== null, "app_state_controller_missing");
            controller.computeCollisionsRequested.connect(function() { ++collisionRequests; });
            minima.enabledForMachineType=true;
            minima.enabledFromUi=true;
            minima.supportednessShadingVisibility=true;
            neediness.enabledForMachineType=true;
            neediness.enabledFromUi=true;
            neediness.supportednessShadingVisibility=true;
            task=loader.createTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try {
                    verify(status===Task.I_Task.Succeeded && loader.applyResult(), "load_failed");
                    verify(info.scene.modelCount===1, "model_count");
                    modelId=String(info.scene.modelIds[0]);
                    phase="loaded";
                    poll.start();
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    })
    Timer {
        id: poll
        interval: 100
        repeat: true
        onTriggered: {
            try {
                if (++root.ticks > 800) { root.fail("computation_deadline");stop();return; }
                const minimum=root.minima.modelIdToResult[root.modelId];
                const shading=root.neediness.modelIdToNeedinessResult[root.modelId];
                root.observed={minimaIds:Object.keys(root.minima.modelIdToResult),needinessIds:Object.keys(root.neediness.modelIdToNeedinessResult),minimum:minimum?minimum.minimaCount:null,unsupported:shading?shading.percentUnsupported:null};
                if (!minimum || !shading || root.minima.status===4 || root.neediness.needinessComputationRunning) return;
                root.verify(minimum.minimaCount===1 && Math.abs(shading.percentUnsupported-50)<0.01, "unsupported_geometry_analysis");
                if (root.phase==="loaded") {
                    root.verify(root.collisionRequests>0, "load_collision_request");
                    root.originalAssignment=root.info.activeKnobs.daguerre_Print.senior_modelGalvoAssignment_enabled;
                    root.seamlineOptions=root.selectionFactory.seamline(!root.originalAssignment);
                    root.changedProfile=root.selectionFactory.applyPrintOptions(root.info.activePrintSetting,root.seamlineOptions,null);
                    root.verify(root.changedProfile,"seamline_profile");
                    root.phase="policy";
                    root.verify(root.project.changePrintSetting(0,root.changedProfile),"apply_seamline_policy");
                    root.verify(root.info.activeKnobs.daguerre_Print.senior_modelGalvoAssignment_enabled!==root.originalAssignment,"seamline_policy_not_changed");
                    root.verify(root.minima.status===4,"seamline_policy_did_not_restart_analysis");
                    root.ticks=0;
                    return;
                }
                if (root.phase==="policy") {
                    root.baselineCollisions=root.collisionRequests;
                    root.commands.oneOff_selectAllModels();
                    root.verify(root.collisionRequests===root.baselineCollisions, "selection_recomputed_collisions");
                    root.commands.setSelectedModelLockings(0);
                    root.commands.translateSelectedModels(Qt.vector3d(5,5,0));
                    root.verify(root.collisionRequests>root.baselineCollisions, "move_collision_request");
                    root.phase="moved";
                    root.ticks=0;
                    return;
                }
                root.baselineCollisions=root.collisionRequests;
                root.commands.deleteSelectedModels();
                root.verify(root.info.scene.modelCount===0 && root.collisionRequests>root.baselineCollisions, "delete_scene_update");
                root.verify(Object.keys(root.minima.modelIdToResult).length===0 && Object.keys(root.neediness.modelIdToNeedinessResult).length===0, "deleted_analysis_retained");
                stop();
                Qt.exit(0);
            } catch(error) { stop();root.fail(error); }
        }
    }
    Timer { interval:120000;running:true;onTriggered:root.fail("deadline") }
}
