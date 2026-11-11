import QtQml
import LibPreForm.Native 1.0 as Native
import SupportGeneration 1.0 as Generation
import Task 1.0 as Task

Timer {
    id: check
    running: true
    interval: 1
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.ProjectTasks projectFactory: Native.ProjectTasks {}
    readonly property var factory: Generation.SupportGenerationTaskFactory
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property QtObject foreign: QtObject {}
    property var task
    property var handles: []
    property var snapshots
    property var scene
    property var model
    property var knobs
    property var contactsFuture
    property var supportsFuture
    property var errorFuture
    property var seed
    property var generated
    property string modelId
    property int contactCount: 0
    property int phase: 0
    property int observedStatus: -1
    property bool retrying: false
    property real sourceVolume
    property string originalIds
    property string originalSupports
    function argument(name) {
        return Qt.application.arguments[Qt.application.arguments.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function ids(value) { return JSON.stringify(value.modelIds.map(String).sort()); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "support_factory",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            contacts: contactCount, hasFactoryError: factory.error.length > 0,
            line: typeof error === "string" ? 0 : error.lineNumber,
            observedStatus: observedStatus,
            contactsFinished: contactsFuture ? contactsFuture.isFinished : false,
            supportsFinished: supportsFuture ? supportsFuture.isFinished : false}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === 0 && !history.canUndo && !history.canRedo,
            "live_scene_changed");
        verify(ids(scene) === originalIds
            && JSON.stringify(scene.haveSupportsModelIds.map(String).sort()) === originalSupports
            && scene.visibleModelsVolume_withSupports_mm3 === sourceVolume
            && model.supports.numContactLocations() === contactCount, "source_scene_changed");
    }
    function start(handle, callback) {
        verify(handle, "task_missing");
        task = handle;
        handles.push(handle);
        task.returning.connect(callback);
        task.start();
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded, "load_failed");
            const profiles = loader.embeddedProfiles();
            verify(profiles.length === 1 && projectFactory.changePrintSetting(0, profiles[0]),
                "select_source_profile");
            history.clear();
            snapshots = loader.prepareModelsResult();
            verify(snapshots.length === 1, "private_scene_missing");
            scene = snapshots[0];
            verify(scene.modelCount === 1 && scene.haveSupportsModelIds.length === 1,
                "supported_fixture_missing");
            modelId = String(scene.haveSupportsModelIds[0]);
            model = scene.qml_modelIdToModel(modelId);
            contactCount = model.supports.numContactLocations();
            verify(contactCount > 0, "source_contacts_missing");
            originalIds = ids(scene);
            originalSupports = JSON.stringify(scene.haveSupportsModelIds.map(String).sort());
            sourceVolume = scene.visibleModelsVolume_withSupports_mm3;
            knobs = resolver.supportKnobs(profiles[0]);
            verify(knobs && resolver.error === "", "source_knobs");
            phase = 1;
            verify(!factory.qml_makeContactLocationsFutureFromCurrentContactLocations(foreign),
                "foreign_model_accepted");
            seed = factory.qml_makeContactLocationsFutureFromCurrentContactLocations(model);
            verify(seed && seed.isFinished && seed.data, "existing_contacts_future");
            const explicit = factory.qml_makeContactLocationsFutureFromCurrentContactLocations(model, -1);
            verify(explicit && explicit.isFinished && explicit.data, "explicit_contacts_threshold");
            verify(!factory.qml_makeContactLocationsFutureFromCurrentContactLocations(model, NaN),
                "invalid_threshold_accepted");
            contactsFuture = argument("--case") === "pending"
                ? factory.qml_makeContactLocationsFuture() : seed;
            supportsFuture = factory.qml_makeFutureSupports();
            verify(contactsFuture && supportsFuture && !supportsFuture.isFinished,
                "native_futures_missing");
            verify(!factory.qml_makeSupportGenerationTask(model, modelId, foreign, seed,
                supportsFuture, scene), "foreign_knobs_accepted");
            verify(!factory.qml_makeSupportGenerationTask(model, modelId, knobs, seed,
                supportsFuture, foreign), "foreign_scene_accepted");
            verify(!supportsFuture.isFinished, "invalid_call_changed_future");
            untouched();
            if (argument("--case") === "clamp") {
                contactsFuture = factory.qml_makeContactLocationsFuture();
                verify(contactsFuture && !contactsFuture.isFinished, "clamp_future_missing");
                verify(!factory.qml_makeClampContactLocationsTask(model, contactsFuture,
                    contactsFuture, knobs.supportGeneration), "self_dependency_accepted");
                phase = 2;
                start(factory.qml_makeClampContactLocationsTask(model, seed, contactsFuture,
                    knobs.supportGeneration), function(result) {
                        try {
                            verify(result === Task.I_Task.Succeeded && contactsFuture.isFinished,
                                "clamp_failed");
                            generate();
                        } catch (error) { fail(error); }
                    });
            } else generate();
        } catch (error) { fail(error); }
    }
    function generate() {
        try {
            phase = 3;
            const name = argument("--case");
            let handle;
            if (name === "existing") handle = factory.qml_makeSupportGenerationTaskUsingExistingModelSettings(
                model, modelId, contactsFuture, supportsFuture, scene);
            else if (name === "existing_error") {
                errorFuture = Task.FuturePrimitiveFactory.makeFutureQString();
                handle = factory.qml_makeSupportGenerationTaskUsingExistingModelSettings(
                    model, modelId, contactsFuture, supportsFuture, scene, errorFuture);
            } else if (name === "replacement") handle = factory.qml_makeReplacementModelSupportGenerationTask(
                model, modelId, model, contactsFuture, supportsFuture, scene, knobs);
            else if (name === "generate_error") {
                errorFuture = Task.FuturePrimitiveFactory.makeFutureQString();
                handle = factory.qml_makeSupportGenerationTask(model, modelId, knobs,
                    contactsFuture, supportsFuture, scene, errorFuture);
            } else handle = factory.qml_makeSupportGenerationTask(model, modelId, knobs,
                contactsFuture, supportsFuture, scene);
            verify(handle && factory.error === "", "generation_task_missing");
            task = handle;
            handles.push(handle);
            task.returning.connect(function(status) {
                Qt.callLater(function() { completed(status); });
            });
            if (name === "cancel") task.cancel();
            else {
                task.start();
                if (name === "pending" && !retrying) {
                    verify(!contactsFuture.isFinished && !supportsFuture.isFinished,
                        "pending_future_completed_early");
                }
            }
        } catch (error) { fail(error); }
    }
    function completed(status) {
        try {
            phase = 4;
            observedStatus = status;
            untouched();
            if (argument("--case") === "pending" && !retrying) {
                verify(status === Task.I_Task.Failed && !contactsFuture.isFinished
                    && !supportsFuture.isFinished, "unfinished_input_policy");
                contactsFuture.data = seed.data;
                verify(contactsFuture.isFinished, "complete_contact_input");
                supportsFuture = factory.qml_makeFutureSupports();
                retrying = true;
                generate();
                return;
            }
            if (argument("--case") === "cancel") {
                verify(status === Task.I_Task.Canceled, "cancel_status");
                Qt.exit(0);
                return;
            }
            verify(status === Task.I_Task.Succeeded && supportsFuture.isFinished,
                "generation_failed");
            generated = supportsFuture.data;
            verify(generated && generated.hasRaft
                && generated.numContactLocations() > 0
                && generated.numContactLocations() <= contactCount, "generated_supports_missing");
            verify(!factory.qml_makeSupportGenerationTask(model, modelId, knobs, seed,
                supportsFuture, scene), "finished_future_reused");
            const replacements = {};
            replacements[modelId] = generated;
            verify(loader.applyPreparedSupports(scene, replacements), "adopt_support_result");
            verify(info.scene.modelCount === 0 && !history.canUndo, "adoption_changed_live_scene");
            snapshots = loader.prepareModelsResult();
            verify(snapshots.length === 1
                && snapshots[0].haveSupportsModelIds.length === 1, "prepared_support_result");
            const preparedVolume = snapshots[0].visibleModelsVolume_withSupports_mm3;
            verify(loader.importModelsResult() && info.scene.haveSupportsModelIds.length === 1
                && history.canUndo, "commit_generated_supports");
            verify(Math.abs(info.scene.visibleModelsVolume_withSupports_mm3 - preparedVolume) < 0.000001,
                "commit_changed_support_geometry");
            history.undo();
            verify(info.scene.modelCount === 0 && !history.canUndo && history.canRedo,
                "undo_generated_supports");
            history.redo();
            verify(info.scene.haveSupportsModelIds.length === 1, "redo_support_count");
            verify(Math.abs(info.scene.visibleModelsVolume_withSupports_mm3 - preparedVolume) < 0.000001,
                "redo_support_geometry");
            verify(info.scene.qml_modelIdToModel(info.scene.haveSupportsModelIds[0]).supports.numContactLocations()
                === generated.numContactLocations(), "redo_contact_locations");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            history.clear();
            start(loader.createImportTask(argument("--source-url")), loaded);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 90000
        onTriggered: check.fail("timeout")
    }
}
