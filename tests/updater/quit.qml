import QtQml
import QtQuick
import QtQuick.Window
import BackgroundUpdater 1.0 as BackgroundUpdater
import LibPreForm 1.0 as LibPreForm

Window {
    id: window
    width: 100
    height: 100
    visible: true
    property int phase: 0
    readonly property var updater: BackgroundUpdater.Updater
    readonly property string mode: Qt.application.arguments[Qt.application.arguments.indexOf("--test-mode") + 1]
    readonly property QtObject blocker: QtObject {
        property bool active: true
        property bool isQuitBlocking: true
        property string stateName: "unsaved_project_fixture"
        signal abortQuitAttempt()
        function beginQuitAttempt() {
            if (window.mode === "quit-cancel") abortQuitAttempt();
            else Qt.quit();
        }
    }
    readonly property LibPreForm.QuitController quit: LibPreForm.QuitController {
        activeQuitBlockingStates: [window.blocker]
    }
    onClosing: close => {
        close.accepted = false;
        window.quit.attemptQuit();
    }
    Connections {
        target: window.updater
        function onRelaunchRequested() { LibPreForm.PreFormApplicationCloser.qml_relaunchPreForm(); }
    }
    Connections {
        target: LibPreForm.PreFormApplicationCloser
        function onClosing() { window.close(); }
    }
    Timer {
        running: true
        repeat: true
        interval: 25
        onTriggered: {
            if (window.phase === 0) {
                window.phase = 1;
                window.updater.searchForUpdate();
            } else if (window.phase === 1 && window.updater.updateState === "update_available") {
                window.phase = 2;
                window.updater.updatePreform();
            } else if (window.phase === 2 && window.updater.updateState === "updated") {
                window.phase = 3;
                window.updater.relaunchPreform();
            } else if (window.phase === 3 && window.mode === "quit-cancel") {
                if (window.updater.relaunchPending || window.quit.attemptingQuit || window.quit.state !== null) {
                    console.error(JSON.stringify({event: "test_failure", case: "updater_quit", code: "cancel_not_propagated"}));
                    Qt.exit(1);
                } else Qt.exit(0);
            }
        }
    }
    Timer {
        running: true
        interval: 20000
        onTriggered: {
            console.error(JSON.stringify({event: "test_failure", case: "updater_quit", code: "timeout", phase: window.phase}));
            Qt.exit(1);
        }
    }
}
