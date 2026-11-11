import QtQml
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import DataCollectionConsent 1.0 as Consent
import Task 1.0 as Task
import NativeCollectionFixture 1.0

QtObject {
    id: check
    property var loadTask
    property var task
    property bool canceled: false
    property bool quitting: false
    readonly property string mode: argument("--mode")
    readonly property url root: argument("--test-root")
    readonly property CollectionFixture fixture: CollectionFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        fixture.fail(typeof error === "string" ? error : "qml_exception");
        Qt.exit(1);
    }
    function load(source, completed) {
        loadTask = loader.createTask(source);
        loadTask.returning.connect(status => {
            try {
                verify(status === Task.I_Task.Succeeded && loader.applyResult(), "collection_project_load_failed");
                completed();
            } catch (error) { fail(error); }
        });
        loadTask.start();
    }
    function prepare() {
        verify(fixture.save(PreForm.DataCollection, root), "collection_contract_save_failed");
        if (mode !== "unknown") Consent.QmlDataCollectionConsent.setUserAnswer(false, mode !== "declined");
        task = PreForm.DataCollection.qml_makeCollectFormFileTaskIfConsent(
            Native.ProjectInfo.scene, Native.ProjectInfo.activeKnobs, fixture.jobUuid());
        if (mode === "unknown" || mode === "declined") {
            verify(task === null, "collection_without_model_consent");
            Qt.exit(0);
            return;
        }
        verify(Consent.QmlDataCollectionConsent.modelLoggingAllowed()
            && !Consent.QmlDataCollectionConsent.allowedToCollectAnalyticsAndDiagnosticData,
            "collection_consent_not_independent");
        verify(task !== null, "collection_task_missing");
        if (mode === "save_error") verify(fixture.blockSave(root), "collection_save_failure_setup");
        if (mode === "unstarted") { Qt.exit(0); return; }
        task.returning.connect(returned);
        if (mode === "cancel_before") {
            canceled = true;
            task.cancel();
        } else if (mode === "cancel_save") {
            task.progressChanged.connect(() => {
                if (!canceled && task.progress > 0) {
                    canceled = true;
                    task.cancel();
                }
            });
        }
        if (mode === "snapshot") load(argument("--second-project"), () => task.start());
        else task.start();
    }
    function returned(status) {
        if (quitting) return;
        try {
            const canceling = mode.startsWith("cancel_");
            verify(status === (canceling ? Task.I_Task.Canceled : Task.I_Task.Succeeded),
                "collection_task_status");
            verify(!canceling || canceled, "collection_cancel_not_requested");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try { load(argument("--project"), prepare); } catch (error) { fail(error); }
    })
    readonly property Timer cancellation: Timer {
        interval: 50
        repeat: true
        running: mode === "cancel_request" || mode === "cancel_upload"
            || mode === "shutdown_request" || mode === "shutdown_upload"
        onTriggered: {
            if (!task || canceled || quitting) return;
            if (fixture.stage(root) !== (mode.endsWith("request") ? "request" : "upload")) return;
            if (mode.startsWith("shutdown_")) {
                quitting = true;
                Qt.exit(0);
            } else {
                canceled = true;
                task.cancel();
            }
        }
    }
    readonly property Timer deadline: Timer {
        interval: 120000
        running: true
        onTriggered: fail("collection_task_deadline")
    }
}
