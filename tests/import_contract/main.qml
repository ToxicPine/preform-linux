import QtQml
import LibPreForm 1.0 as PreForm
import NativeImportContractFixture 1.0

Timer {
    id: check
    running: true
    interval: 1
    readonly property PreForm.QmlImportSTLOBJState controller: PreForm.QmlImportSTLOBJState {}
    readonly property ImportContractFixture fixture: ImportContractFixture {}
    property int notifications: 0
    readonly property Connections observer: Connections {
        target: controller
        function onStateChanged() { ++check.notifications; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function checkNotifications() {
        for (const name of ["scanToModelMode", "headlessMode", "shouldGroupImportedModels",
            "importForModelReload", "silentModelReload", "shouldForceImportAsMultiModel"]) {
            const previous = notifications;
            controller[name] = false;
            verify(notifications === previous, "unchanged_mode_notified");
            controller[name] = true;
            verify(notifications === previous + 1, "mode_change_not_notified");
            controller[name] = true;
            verify(notifications === previous + 1, "repeated_mode_notified");
            controller[name] = false;
            verify(notifications === previous + 2, "mode_reset_not_notified");
        }
        for (const entry of [{name: "importedModelsGroupName", value: "Imported λ", empty: ""},
            {name: "fileUrls", value: ["file:///tmp/model-%CE%BB.stl"], empty: []}]) {
            const previous = notifications;
            controller[entry.name] = entry.empty;
            verify(notifications === previous, "unchanged_value_notified");
            controller[entry.name] = entry.value;
            verify(notifications === previous + 1, "value_change_not_notified");
            controller[entry.name] = entry.value;
            verify(notifications === previous + 1, "repeated_value_notified");
            controller[entry.name] = entry.empty;
            verify(notifications === previous + 2, "value_reset_not_notified");
        }
    }
    onTriggered: {
        try { checkNotifications(); }
        catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "import_contract",
                code: typeof error === "string" ? error : "qml_exception", notifications}));
            Qt.exit(1); return;
        }
        const arguments = Qt.application.arguments;
        const url = arguments[arguments.indexOf("--contract") + 1];
        if (!fixture.save(controller, url)) {
            console.error(JSON.stringify({event: "test_failure", case: "import_contract", code: "contract_write_failed"}));
            Qt.exit(1);
        } else Qt.exit(0);
    }
}
