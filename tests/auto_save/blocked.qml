import QtQml
import LibPreForm.Native 1.0 as Native
import NativeAutoSaveFixture 1.0

Timer {
    interval: 1
    running: true
    readonly property AutoSaveFixture fixture: AutoSaveFixture {}
    readonly property AutoSaveTracker tracker: AutoSaveTracker {}
    onTriggered: {
        try {
            const manager = Native.AutoSaveManagerFactory.create(tracker);
            let notifications = 0;
            manager.triggered.connect(function() { notifications++; });
            manager.enabledChanged.connect(function() { notifications++; });
            manager.autoSaveRequestedChanged.connect(function() { notifications++; });
            if (manager.enabled || manager.hasRecoverableAutoSave || manager.autoSaveRequested
                    || manager.autoSaveCreationDateString !== "" || fixture.filePath(manager) !== "")
                throw "blocked_controller_properties";
            manager.enabled = true;
            manager.qml_setIntervalMinutes(0);
            tracker.isProjectDirty = true;
            tracker.isProjectEmpty = false;
            manager.startTimer();
            manager.onUserSaved();
            manager.discardAutoSave();
            manager.triggerIfRequested();
            if (fixture.timer(manager).active || notifications !== 0) throw "blocked_controller_side_effect";
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"auto_save_blocked",
                code:typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
