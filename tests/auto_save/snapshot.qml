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
            const args = Qt.application.arguments;
            const manager = Native.AutoSaveManagerFactory.create(tracker);
            if (args.indexOf("--recover") >= 0) {
                if (!manager.hasRecoverableAutoSave || !fixture.exists(manager)
                        || manager.autoSaveCreationDateString !== "14.11.2023 22:13:20")
                    throw "crash_recovery_snapshot";
            } else if (!fixture.writeRecovery(manager)) {
                throw "recovery_write";
            }
            if (args.indexOf("--crash") >= 0) fixture.crash();
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"auto_save_snapshot",
                code:typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
