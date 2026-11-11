import QtQml
import BackgroundUpdater 1.0 as BackgroundUpdater

QtObject {
    id: check
    readonly property var updater: BackgroundUpdater.Updater
    readonly property string mode: Qt.application.arguments[Qt.application.arguments.indexOf("--test-mode") + 1]
    property int phase: 0
    property int relaunches: 0
    property int notices: 0
    property int installs: 0

    function require(condition, code) {
        if (!condition) throw code;
    }
    readonly property Connections events: Connections {
        target: check.updater
        function onRelaunchRequested() { check.relaunches++; }
        function onUpdateAvailable() { check.notices++; }
        function onUpdateInstalled() { check.installs++; }
    }
    readonly property Timer tick: Timer {
        running: true
        repeat: true
        interval: 25
        onTriggered: {
            try { check.advance(); }
            catch (error) {
                console.error(JSON.stringify({event: "test_failure", case: "updater",
                    code: typeof error === "string" ? error : "qml_exception", phase: check.phase,
                    update_state: check.updater.updateState, error_code: check.updater.errorCode,
                    last_exit_code: check.updater.lastExitCode}));
                Qt.exit(1);
            }
        }
    }
    function advance() {
    const u = check.updater;
    if (check.phase === 0) {
        check.require(u.currentVersion === Qt.application.version, "community_version");
        if (check.mode === "disabled") {
                const formatIndex = Qt.application.arguments.indexOf("--test-format");
                if (formatIndex >= 0) check.require(u.packageFormat === Qt.application.arguments[formatIndex + 1], "disabled_package_format");
            check.require(!u.backgroundUpdaterEnabled && u.updateState === "disabled", "disabled_backend");
            u.startEditing();
            u.autoUpdateActive = true;
            u.notifyOnUpdate = true;
            u.leaveEditing(true);
            u.searchForUpdate();
            u.updatePreform();
            u.relaunchPreform();
            check.require(!u.autoUpdateActive && !u.notifyOnUpdate && !u.relaunchPending && u.updateState === "disabled", "disabled_actions");
            check.phase = 99;
            return;
        }
        check.require(u.backgroundUpdaterEnabled && u.updateState === "general", "enabled_backend");
        const releaseIndex = Qt.application.arguments.indexOf("--test-release-url");
        check.require(releaseIndex >= 0 && u.releaseUrl === Qt.application.arguments[releaseIndex + 1], "configured_release_repository");
            check.require(u.packageFormat === "appimage", "enabled_package_format");
        if (check.mode === "restored") {
            check.require(!u.autoUpdateActive && u.notifyOnUpdate, "saved_preferences");
            Qt.exit(0);
            return;
        }
        check.require(!u.autoUpdateActive && !u.notifyOnUpdate, "default_opt_in");
        u.startEditing();
        u.autoUpdateActive = true;
        u.notifyOnUpdate = true;
        u.leaveEditing(false);
        check.require(!u.autoUpdateActive && !u.notifyOnUpdate, "cancel_preferences");
        if (check.mode === "auto") {
            u.startEditing();
            u.autoUpdateActive = true;
            u.leaveEditing(true);
            check.phase = 90;
            return;
        }
        if (check.mode !== "real") {
            u.startEditing();
            u.notifyOnUpdate = true;
            u.leaveEditing(true);
        }
        check.phase = check.mode === "real" ? 50 : 1;
        u.searchForUpdate();
        u.searchForUpdate(); // A busy controller must not queue a second process.
        return;
    }
    if (check.phase === 99) {
        check.require(u.updateState === "disabled" && check.relaunches === 0, "disabled_remains_idle");
        Qt.exit(0);
    } else if (check.phase === 1 && u.updateState !== "searching") {
        check.require(u.updateState === "general" && u.showUpdateNotAvailable, "already_current");
        check.phase = 2;
        u.searchForUpdate();
    } else if (check.phase === 2 && u.updateState !== "searching") {
        check.require(u.updateState === "unrecoverable_error" && u.errorCode === "update_check_failed" && u.lastExitCode === 7, "check_failure");
        check.phase = 3;
        u.searchForUpdate();
    } else if (check.phase === 3 && u.updateState !== "searching") {
        check.require(u.updateState === "update_available" && check.notices === 1 && u.errorCode === "", "retry_available");
        check.phase = 4;
        u.updatePreform();
        u.updatePreform();
    } else if (check.phase === 4 && u.updateState !== "updating") {
        check.require(u.updateState === "unrecoverable_error" && u.errorCode === "update_install_failed" && u.lastExitCode === 6, "install_failure");
        check.phase = 5;
        u.qml_CheckForUpdates();
    } else if (check.phase === 5 && u.updateState !== "searching") {
        check.require(u.updateState === "update_available", "retry_install_check");
        check.phase = 6;
        u.updatePreform();
    } else if (check.phase === 6 && u.updateState !== "updating") {
        check.require(u.updateState === "updated" && check.installs === 1, "installed");
        u.relaunchPreform();
        check.require(u.relaunchPending && check.relaunches === 1, "relaunch_request");
        u.relaunchPreform();
        check.require(check.relaunches === 1, "duplicate_relaunch");
        u.cancelRelaunch();
        check.require(!u.relaunchPending, "cancel_relaunch");
        Qt.exit(0);
    } else if (check.phase === 50 && u.updateState !== "searching") {
        check.require(u.updateState === "update_available", "native_check_available");
        check.phase = 51;
        u.updatePreform();
    } else if (check.phase === 51 && u.updateState !== "updating") {
        check.require(u.updateState === "updated" && check.installs === 1, "native_install");
        Qt.exit(0);
    } else if (check.phase === 90 && u.updateState === "updated") {
        check.require(check.installs === 1 && check.notices === 0, "automatic_install");
        Qt.exit(0);
    }
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 60000
        onTriggered: {
            console.error(JSON.stringify({event: "test_failure", case: "updater", code: "timeout", phase: check.phase}));
            Qt.exit(1);
        }
    }
}
