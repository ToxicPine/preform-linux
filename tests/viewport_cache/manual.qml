import QtQuick
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Printability 1.0 as Printability
import Neediness 1.0 as Neediness
import Form4.Tasks 1.0 as Form4
import Task 1.0 as Task

Item {
    id: root
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property var controller: Lib.AppState.cacheUpdateController
    readonly property var manager: Lib.AppState.manualSupportModeManager
    readonly property var info: Native.ProjectInfo
    readonly property var minima: Printability.MinimaCache
    readonly property var neediness: Neediness.NeedinessCache
    readonly property bool overlap: Qt.application.arguments.indexOf("--overlap-updates") >= 0
    property var task
    property string modelId: ""
    property int sourceContacts: 0
    property string phase: "load"
    property int ticks: 0
    property real settledSince: 0
    property int pendingAfterDelete: 0
    property var originalAnalysis
    property var observed
    Binding { target: root.minima; property: "scene"; value: root.info.scene }
    Binding { target: root.minima; property: "enabledForMachineType"; value: true }
    Binding { target: root.minima; property: "enabledFromUi"; value: true }
    Binding { target: root.minima; property: "supportednessShadingVisibility"; value: true }
    Binding { target: root.neediness; property: "scene"; value: root.info.scene }
    Binding { target: root.neediness; property: "deviceTaskFactory"; value: Form4.Form4TaskFactory }
    Binding { target: root.neediness; property: "knobs"; value: root.info.activeKnobs }
    Binding { target: root.neediness; property: "supportSettings"; value: Native.SupportSettingsTracker.supportSettings }
    Binding { target: root.neediness; property: "enabledForMachineType"; value: true }
    Binding { target: root.neediness; property: "enabledFromUi"; value: true }
    Binding { target: root.neediness; property: "supportednessShadingVisibility"; value: true }
    function argument(name) { const args=Qt.application.arguments;return args[args.indexOf(name)+1]; }
    function verify(value, code) { if (!value) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"viewport_cache_manual",code:typeof error==="string"?error:"qml_exception",line:typeof error==="string"?0:error.lineNumber,phase:phase,observed:observed,minimaStatus:minima.status,needinessStatus:neediness.status,pendingAfterDelete:pendingAfterDelete}));
        Qt.exit(1);
    }
    function unchanged() {
        verify(info.scene.qml_modelIdToModel(modelId).supports.numContactLocations()===sourceContacts && !Native.CommandHistory.canUndo,"manual_edit_changed_project");
    }
    function result() {
        if (ticks<5 || minima.status===4 || neediness.needinessComputationRunning) return null;
        const minimum=minima.modelIdToResult[modelId];
        const shading=neediness.modelIdToNeedinessResult[modelId];
        return minimum && shading ? {minima:minimum.minimaCount,unsupported:shading.percentUnsupported} : null;
    }
    function next(value) { phase=value;ticks=0; }
    Component.onCompleted: Qt.callLater(function() {
        try {
            verify(controller !== null,"controller_missing");
            manager.modelTemporaryContactLocationsUpdated.connect(function(identifier) {
                try {
                    if (!overlap || phase!=="delete" || String(identifier)!==modelId || manager.hasContactLocations) return;
                    pendingAfterDelete=Object.keys(neediness.modelIdToTask).length;
                    verify(pendingAfterDelete>0,"delete_analysis_not_pending");
                    verify(manager.canUndo,"overlap_undo_unavailable");
                    next("restore");
                    manager.undo();
                    verify(Object.keys(neediness.modelIdToTask).length>0,"restore_analysis_not_pending");
                } catch(error) { fail(error); }
            });
            task=loader.createTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try {
                    verify(status===Task.I_Task.Succeeded && loader.applyResult(),"load_failed");
                    verify(info.scene.haveSupportsModelIds.length>0,"supported_fixture");
                    modelId=String(info.scene.haveSupportsModelIds[0]);
                    sourceContacts=info.scene.qml_modelIdToModel(modelId).supports.numContactLocations();
                    verify(sourceContacts>0,"source_contacts");
                    Native.CommandHistory.clear();
                    manager.qml_enterManualSupportMode(info.scene,[info.scene.haveSupportsModelIds[0]]);
                    next("initialize");poll.start();
                } catch(error) { fail(error); }
            });task.start();
        } catch(error) { fail(error); }
    })
    Timer {
        id: poll
        interval: root.overlap ? 1 : 100
        repeat: true
        onTriggered: {
            try {
                if (++ticks>(root.overlap ? 60000 : 600)) throw "phase_deadline";
                unchanged();
                if (phase==="initialize") {
                    if (!manager.initialized || !manager.hasContactLocations) return;
                    const value=result();if (!value) return;
                    verify(value.minima===0 && value.unsupported===0,"supported_baseline");
                    originalAnalysis=value;
                    manager.qml_selectAllContactLocations();next("select");
                } else if (phase==="select") {
                    if (!manager.hasSelectedContactLocations) return;
                    next("delete");
                    manager.qml_deleteSelectedContactLocations();
                } else if (phase==="delete") {
                    if (overlap || manager.hasContactLocations) return;
                    const value=result();if (!value) return;
                    observed=value;
                    verify(value.minima===1 && value.unsupported===100,"empty_manual_contacts_analysis");
                    verify(manager.canUndo,"manual_undo_unavailable");
                    manager.undo();next("restore");
                } else if (phase==="restore") {
                    if (!manager.hasContactLocations) return;
                    const value=result();if (!value) return;
                    observed=value;
                    verify(value.minima===originalAnalysis.minima && value.unsupported===originalAnalysis.unsupported,"undo_analysis");
                    if (settledSince===0) settledSince=Date.now();
                    if (Date.now()-settledSince<1000) return;
                    manager.exitManualSupportMode();next("exit");
                } else if (phase==="exit") {
                    const value=result();if (!value) return;
                    observed=value;
                    verify(value.minima===originalAnalysis.minima && value.unsupported===originalAnalysis.unsupported,"exit_scene_analysis");
                    verify(!manager.initialized,"manual_session_retained");
                    stop();Qt.exit(0);
                }
            } catch(error) { stop();root.fail(error); }
        }
    }
    Timer { interval:120000;running:true;onTriggered:root.fail("deadline") }
}
