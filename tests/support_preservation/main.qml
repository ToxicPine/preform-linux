import QtQml
import LibPreForm.Native 1.0 as Native
import SLA.UI 1.0 as SLA
import Task 1.0 as Task
import knobs 1.0 as Knobs

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property SLA.QmlPreserveSupportsState backend: SLA.QmlPreserveSupportsState {}
    property var task
    property var handles: []
    property Knobs.SupportSettingsProvider targetKnobs
    property var sourceSupport
    property int pending: 0
    property int contacts: 0
    property int phase: 0
    property real originalVolume: 0
    property string originalProfile

    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "support_preservation",
            code: typeof error === "string" ? error : "qml_exception", phase: phase}));
        Qt.exit(1);
    }
    function apply() {
        try {
            phase = 3;
            backend.qml_applyNewSupports();
            const ids = Object.keys(backend.modelIdToSupports);
            verify(ids.length === 1, "regenerated_support_count");
            const result = backend.modelIdToSupports[ids[0]];
            verify(result.hasContactLocations && result.numContactLocations() === contacts, "contact_locations_not_preserved");
            verify(sourceSupport.hasRaft && sourceSupport.numContactLocations() === contacts, "source_supports_modified");
            verify(Native.ProjectInfo.scene.haveSupportsModelIds.length === 1
                && Native.ProjectInfo.scene.visibleModelsVolume_withSupports_mm3 === originalVolume
                && String(Native.ProjectInfo.activePrintSetting.id) === originalProfile, "live_project_modified");
            verify(!backend.futureErrorString || backend.futureErrorString.data === "", "generation_error");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_supported_project");
            phase = 1;
            const scene = Native.ProjectInfo.scene;
            verify(scene.haveSupportsModelIds.length === 1, "source_supported_model_count");
            sourceSupport = scene.qml_modelIdToModel(scene.haveSupportsModelIds[0]).supports;
            contacts = sourceSupport.numContactLocations();
            verify(contacts > 0 && sourceSupport.hasRaft, "source_support_geometry");
            originalVolume = scene.visibleModelsVolume_withSupports_mm3;
            originalProfile = String(Native.ProjectInfo.activePrintSetting.id);
            const setting = Native.ProjectInfo.activePrintSetting;
            const resolved = resolver.resolveSupportOverrides(setting,
                {raft_type: "FULL_RAFT", density: 1.2, touchpoint_size_mm: 0.7});
            verify(resolver.error === "", "resolve_support_knobs");
            targetKnobs = resolver.applySupportOverrides(resolver.supportKnobs(setting), resolved, false);
            verify(targetKnobs && resolver.error === "", "apply_support_knobs");
            backend.scene = scene;
            backend.supportKnobs = targetKnobs;
            backend.modelIds = scene.haveSupportsModelIds;
            handles = backend.qml_generateSupportsFromContactLocations();
            pending = handles.length;
            verify(pending > 0, "support_tasks_missing");
            phase = 2;
            for (const handle of handles) handle.returning.connect(function(status) {
                if (status !== Task.I_Task.Succeeded) { fail("native_support_task_failed"); return; }
                if (--pending === 0) Qt.callLater(check.apply);
            });
            for (const handle of handles) handle.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            const index = Qt.application.arguments.indexOf("--source-url");
            verify(index >= 0, "source_argument_missing");
            task = loader.createTask(Qt.application.arguments[index + 1]);
            verify(task, "load_task_missing");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
