import QtQml
import LibPreForm.Native 1.0 as Native
import NativeAutoSaveFixture 1.0

Timer {
    id: check
    interval: 20
    repeat: true
    running: true
    readonly property AutoSaveFixture fixture: AutoSaveFixture {}
    readonly property AutoSaveTracker tracker: AutoSaveTracker {}
    property var manager
    property var clock
    property var events: []
    property int phase: 0
    property int eventsBeforeDestroy: 0
    function argument(name) { const args = Qt.application.arguments; return args[args.indexOf(name) + 1]; }
    function verify(condition, code) { if (!condition) throw code; }
    function observe() {
        manager.autoSaveRequestedChanged.connect(function() { events.push("requested:" + manager.autoSaveRequested + ":" + manager.enabled); });
        manager.triggered.connect(function() { events.push("triggered:" + manager.autoSaveRequested); });
        manager.enabledChanged.connect(function() { events.push("enabled:" + manager.enabled); });
    }
    onTriggered: {
        try {
            if (phase === 0) {
                manager = Native.AutoSaveManagerFactory.create(tracker);
                clock = fixture.timer(manager);
                verify(manager.enabled && !manager.hasRecoverableAutoSave && !manager.autoSaveRequested
                    && manager.autoSaveCreationDateString === "", "initial_properties");
                verify(clock && clock.singleShot && clock.interval === 120000 && !clock.active, "initial_timer");
                verify(fixture.discardedResult(manager) && fixture.save(manager, argument("--test-root")), "typed_contract");
                verify(fixture.writeRecovery(manager) && !manager.hasRecoverableAutoSave, "startup_recovery_snapshot");
                fixture.dispose(manager);
                manager = Native.AutoSaveManagerFactory.create(tracker);
                verify(manager.hasRecoverableAutoSave && manager.autoSaveCreationDateString === "14.11.2023 22:13:20", "recovery_metadata");
                let recoveredChanges = 0;
                manager.hasRecoverableAutoSaveChanged.connect(function() { recoveredChanges++; });
                manager.discardAutoSave();
                manager.discardAutoSave();
                verify(!manager.hasRecoverableAutoSave && !fixture.exists(manager)
                    && manager.autoSaveCreationDateString === "" && recoveredChanges === 1, "discard_once");
                fixture.dispose(manager);
                fixture.preferences().setAutoSaveEnabled(false);
                manager = Native.AutoSaveManagerFactory.create(tracker);
                verify(!manager.enabled, "disabled_preference_snapshot");
                fixture.preferences().setAutoSaveEnabled(true);
                verify(!manager.enabled, "preferences_require_explicit_apply");
                manager.setEnabled(true);
                clock = fixture.timer(manager);
                manager.qml_setIntervalMinutes(0);
                observe();
                manager.startTimer();
                verify(!clock.active, "clean_project_guard");
                tracker.isProjectDirty = true;
                verify(!clock.active, "empty_project_guard");
                tracker.isProjectEmpty = false;
                verify(clock.active, "dirty_project_starts_timer");
                const identity = fixture.timerId(manager);
                manager.startTimer();
                verify(identity === fixture.timerId(manager), "active_timer_not_restarted");
                phase = 1;
            } else if (phase === 1) {
                verify(manager.autoSaveRequested && !clock.active && JSON.stringify(events) === '["requested:true:true"]', "single_shot_request");
                manager.triggerIfRequested();
                manager.triggerIfRequested();
                verify(!manager.autoSaveRequested && JSON.stringify(events) === '["requested:true:true","triggered:false"]', "deferred_trigger_once");
                manager.startTimer();
                phase = 2;
            } else if (phase === 2) {
                verify(manager.autoSaveRequested && fixture.writeRecovery(manager), "second_request");
                manager.enabled = false;
                verify(!manager.autoSaveRequested && !clock.active && !fixture.exists(manager), "disable_clears_pending_file");
                verify(JSON.stringify(events.slice(-2)) === '["requested:false:false","enabled:false"]', "disable_notification_order");
                const count = events.length;
                manager.setEnabled(false);
                tracker.isProjectDirty = false;
                tracker.isProjectDirty = true;
                verify(!clock.active && events.length === count, "disabled_noops");
                manager.setEnabled(true);
                verify(clock.active, "enable_restarts_dirty_project");
                phase = 3;
            } else if (phase === 3) {
                verify(manager.autoSaveRequested && fixture.writeRecovery(manager), "pending_before_user_save");
                manager.qml_setIntervalMinutes(2);
                manager.onUserSaved();
                verify(clock.active && !fixture.exists(manager) && manager.autoSaveRequested, "user_save_cooldown");
                const identity = fixture.timerId(manager);
                manager.startTimer();
                verify(identity === fixture.timerId(manager), "cooldown_not_restarted");
                manager.triggerIfRequested();
                manager.enabled = false;
                const temporary = fixture.newTracker();
                const transient = Native.AutoSaveManagerFactory.create(temporary);
                transient.qml_setIntervalMinutes(0);
                transient.autoSaveRequestedChanged.connect(function() { events.push("late"); });
                temporary.isProjectDirty = true;
                temporary.isProjectEmpty = false;
                verify(fixture.timer(transient).active && fixture.destroyTracker(temporary, transient), "tracker_owns_controller_timer");
                eventsBeforeDestroy = events.length;
                phase = 4;
            } else {
                verify(events.length === eventsBeforeDestroy, "destroyed_timer_callback");
                Qt.exit(0);
            }
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"auto_save",phase:phase,
                code:typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
