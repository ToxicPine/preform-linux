import QtQuick
import QtQuick.Window
import Core.Rendering 1.0 as Rendering
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import ModelEditUtils 1.0 as ModelEditUtils
import Neediness 1.0 as Neediness
import PreFormPluginManager 1.0 as Plugins
import Task 1.0 as Task

Window {
    id: root
    width:800
    height:600
    visible:true
    readonly property var info: Native.ProjectInfo
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property var cache: Neediness.SeamlineCache
    property var task
    property var records:[]
    readonly property int expectedCount:1
    property string phase:"load"
    property int changes:0
    property int framesBefore:0
    property int waitTicks:0
    property var selectedProfile
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(condition,code) { if(!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"viewport_cache_seamline",code:typeof error==="string"?error:"qml_exception",phase:phase,changes:changes,records:records,line:typeof error==="string"?0:error.lineNumber}));
        Qt.exit(1);
    }
    function waitForRender(nextPhase) {
        framesBefore=renderer.qml_getRenderMetrics().fullFrames;
        waitTicks=0;
        phase=nextPhase;
    }
    Rendering.RenderTaskScheduler { id:scheduler }
    Rendering.RenderingInterface {
        id:renderer
        renderTaskScheduler:scheduler
        scene:root.info.scene
        cameraPose:Lib.AppState.cameraManager.cameraPose
        minZoom:Lib.AppState.cameraManager.minZoom
        drawMode:Rendering.DrawMode.DM_NORMAL
        renderingSurfaceType:Rendering.RenderingSurfaceType.Resin
        colorSchemeMode:Rendering.ColorSchemeMode.Light
        showBuildVolumeOverlay:true
        renderMetricsEnabled:true
        texturingParams:ModelEditUtils.TexturingParameters
        manualSupportModeManager:Lib.AppState.manualSupportModeManager
        renderingKnobs:root.info.activeKnobs.rendering
        seamlineMode:Rendering.SeamlineMode.Center
        modelIdToSeamlineResult:root.cache.modelIdToResult
        shouldDrawModelSeamline:true
        buildVolumeViewSettings:Plugins.Manager.qml_getBuildVolumeViewSettings(
            Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds(root.info.activeMachineTypeId)[0])
        onRequestChangeCameraPose:(pose,animate)=>{
            const camera=Lib.AppState.cameraManager;
            if(animate) camera.animate(pose); else camera.setCameraPose(pose);
        }
    }
    Rendering.RenderingDrawArea {
        anchors.fill:parent
        renderingInterface:renderer
        continuousDraw:true
    }
    Component.onCompleted:Qt.callLater(function() {
        try {
            cache.seamlinesChanged.connect(function(){++changes;});
            task=loader.createTask(argument("--source-url"));
            verify(task,"load_task");
            task.returning.connect(function(status) {
                try {
                    verify(status===Task.I_Task.Succeeded && loader.applyResult(),"load_failed");
                    verify(info.scene.modelCount===1,"source_model");
                    const machines=Plugins.Manager.qml_MachineTypeModelsFromMachineTypeIds("DGSR-1-0");
                    verify(machines.length>0,"form3l_machine");
                    selectedProfile=factory.defaultMaterialProfile(machines[0]);
                    verify(selectedProfile && project.changePrintSetting(0,selectedProfile),"form3l_profile");
                    verify(String(info.activeMachineTypeId)==="DGSR-1-0","form3l_active");
                    const back=info.activeKnobs.rendering.platformView_BackSeamline_mm;
                    const front=info.activeKnobs.rendering.platformView_FrontSeamline_mm;
                    verify(Number.isFinite(back) && Number.isFinite(front) && (back!==0 || front!==0),"seamline_distances");
                    records.push({stage:"profile",machine:String(info.activeMachineTypeId),material:selectedProfile.versionedMaterialCode,back:back,front:front});
                    Native.ProjectCommands.oneOff_selectAllModels();
                    Native.ProjectCommands.setSelectedModelLockings(0);
                    waitForRender("loaded");
                    poll.start();
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    })
    Timer {
        id:poll
        interval:100
        repeat:true
        onTriggered:{
            try {
                if(++waitTicks>500) throw "render_timeout";
                const frames=renderer.qml_getRenderMetrics().fullFrames;
                const entries=cache.modelIdToResult;
                if(frames<framesBefore+3 || waitTicks<5) return;
                const ids=cache.getModelIdsWithSeamline(info.scene.visiblePrintModelIds,entries);
                const count=cache.countModelsWithSeamline(info.scene.visiblePrintModelIds,entries);
                verify(count===ids.length,"seamline_count_consistency");
                if(phase==="loaded" || phase==="shown") {
                    if(Object.keys(entries).length!==1) return;
                    verify(count===expectedCount,"seamline_geometry_result");
                    records.push({stage:phase,count:count,ids:ids.map(String),frames:frames,changes:changes,cacheIds:Object.keys(entries)});
                    if(phase==="loaded") {
                        Native.ProjectCommands.hideSelectedModels();
                        verify(info.scene.visiblePrintModelIds.length===0,"hide_model");
                        waitForRender("hidden");
                    } else {
                        Native.ProjectCommands.oneOff_selectAllModels();
                        Native.ProjectCommands.deleteSelectedModels();
                        verify(info.scene.modelCount===0,"delete_model");
                        waitForRender("deleted");
                    }
                } else {
                    if(Object.keys(entries).length!==0) return;
                    verify(count===0,"empty_scene_seamline_result");
                    records.push({stage:phase,count:count,frames:frames,changes:changes,cacheIds:Object.keys(entries)});
                    if(phase==="hidden") {
                        Native.ProjectCommands.setHiddenModels([]);
                        verify(info.scene.visiblePrintModelIds.length===1,"show_model");
                        waitForRender("shown");
                    } else {
                        stop();
                        Qt.exit(0);
                    }
                }
            } catch(error) { stop();root.fail(error); }
        }
    }
    Timer { interval:120000;running:true;onTriggered:root.fail("deadline") }
}
