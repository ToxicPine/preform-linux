import QtQuick
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as PrintSettings
import PreFormPluginManager 1.0 as Plugins
import Task 1.0 as Task
import Core.Rendering 1.0 as Rendering

SaveWindow {
    id: check
    property var controller
    property var task
    property int thumbnails: 0
    property int returnedStatus: -1
    property bool canceled: false
    property real cancelProgress: -1
    property bool queued: false
    readonly property var saveScheduler: ["cancel_queued", "destroy_scheduler", "shutdown_render"].includes(mode)
        ? delayedScheduler : g_renderTaskScheduler
    Rendering.RenderTaskScheduler { id: delayedScheduler }
    readonly property bool render: !["no_preview", "autosave", "three"].includes(mode)
    Component {
        id: controllerComponent
        PreForm.SaveFormFileController {
            projectInfo: Native.ProjectInfo
            registry: PrintSettings.Registry
            printSettingsApi: PrintSettings.API
            scheduler: check.saveScheduler
            pluginManager: Plugins.Manager
            projectModifiedTracker: PreForm.AppState.projectModifiedTracker
        }
    }
    function saveRecord() {
        verify(fixture.save({mode:mode, status:returnedStatus, thumbnails:thumbnails,
            canceled:canceled, cancel_progress:cancelProgress, queued:queued, frames:frames()}, root), "save_result_write_failed");
    }
    function complete() {
        try {
            verify(returnedStatus === (mode.startsWith("cancel_") ? Task.I_Task.Canceled
                : ["failure", "destroy_scheduler"].includes(mode) ? Task.I_Task.Failed : Task.I_Task.Succeeded), "save_task_status");
            verify(!mode.startsWith("cancel_") || canceled, "save_cancel_not_requested");
            verify(thumbnails === (render && !["cancel_before", "cancel_render", "cancel_queued", "destroy_scheduler"].includes(mode)
                && mode !== "destroy_controller" ? 1 : 0), "save_thumbnail_notifications");
            if (mode !== "snapshot") {
                verify(Native.ProjectInfo.projectName === "Live project λ" && Native.ProjectInfo.buildVolumeCount === 2,
                    "save_mutated_live_project");
            } else verify(Native.ProjectInfo.projectName === "Changed after capture" && Native.ProjectInfo.buildVolumeCount === 1,
                "save_snapshot_changed_live_project");
            verify(PreForm.AppState.projectModifiedTracker.isProjectDirty
                && !PreForm.AppState.projectModifiedTracker.hasProjectUrl, "save_reset_tracking");
            saveRecord();
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function requestCancel() { cancelProgress=task.progress;canceled=true;task.cancel(); }
    onReady: {
        try {
            factory.setProjectName("Live project λ");
            factory.renameBuildVolume(0,"Primary λ");
            verify(factory.duplicateBuildVolume(0)===1,"save_duplicate_failed");
            factory.renameBuildVolume(1,"Secondary β");
            PreForm.AppState.projectModifiedTracker.startProjectTracking();
            factory.renameBuildVolume(0,"Primary edited");
            controller=controllerComponent.createObject(check);
            verify(controller!==null,"save_controller_creation_failed");
            verify(fixture.describe(controller,root),"save_contract_write_failed");
            verify(fixture.observe(controller),"save_signal_observer_failed");
            fixture.thumbnailsReady.connect(()=>{
                try {
                    thumbnails++;
                    if(mode==="cancel_after_render")requestCancel();
                } catch(error){fail(error);}
            });
            const indices = mode==="subset"?[1]:mode==="reordered"?[1,0]:mode==="filtered"?[-1,99,1]:[];
            task=mode==="default"?controller.dispatchSaveFormFile(destination,indices)
                :mode==="three"?controller.dispatchSaveFormFile(destination,indices,false)
                :controller.dispatchSaveFormFile(destination,indices,render,mode!=="autosave");
            verify(task!==null&&task.returnStatus===Task.I_Task.Initial,"save_task_not_unstarted");
            verify(thumbnails===0&&fixture.pending(saveScheduler)===0,"save_rendered_during_dispatch");
            if(mode==="unstarted") {saveRecord();Qt.exit(0);return;}
            task.returning.connect(status=>{
                returnedStatus=status;
                if(mode==="cancel_queued")renderingScheduler=delayedScheduler;
                drawing=true;
                settle.start();
            });
            task.progressChanged.connect(()=>{
                if(canceled)return;
                if(mode==="cancel_render"&&task.progress>0)requestCancel();
                if(mode==="cancel_write"&&task.progress>=0.5)requestCancel();
                if(mode==="shutdown_write"&&task.progress>=0.5) {saveRecord();Qt.exit(0);}
            });
            if(mode==="snapshot") {
                loadTask=loader.createTask(argument("--second-project"));
                loadTask.returning.connect(status=>{
                    try {
                        verify(status===Task.I_Task.Succeeded&&loader.applyResult(),"save_second_project_load_failed");
                        factory.setProjectName("Changed after capture");
                        factory.renameBuildVolume(0,"Changed primary");
                        task.start();
                    }catch(error){fail(error);}
                });
                loadTask.start();
            } else if(mode==="cancel_before") requestCancel();
            else task.start();
            if(mode==="destroy_controller")controller.destroy();
        }catch(error){fail(error);}
    }
    Timer {
        interval:10;repeat:true;running:true
        onTriggered: {
            if(!task||queued||!["cancel_queued","destroy_scheduler","shutdown_render"].includes(mode))return;
            try {
                if(fixture.pending(saveScheduler)<=0)return;
                queued=true;
                if(mode==="cancel_queued")requestCancel();
                else if(mode==="destroy_scheduler")fixture.destroyObject(saveScheduler);
                else {saveRecord();Qt.exit(0);}
            }catch(error){fail(error);}
        }
    }
    Timer {id:settle;interval:500;onTriggered:complete()}
}
