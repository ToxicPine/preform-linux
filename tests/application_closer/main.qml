import QtQml
import QtQuick
import QtQuick.Window
import LibPreForm 1.0 as PreForm
import UI 1.1 as UI
import NativeApplicationCloserFixture 1.0

Window {
    id: window
    width: 100
    height: 100
    visible: true
    property int phase: 0
    property int closingSignals: 0
    readonly property string mode: argument("--test-mode")
    readonly property var closer: PreForm.PreFormApplicationCloser
    readonly property ApplicationCloserFixture fixture: ApplicationCloserFixture {}
    readonly property QtObject blocker: QtObject {
        property bool active: true
        property bool isQuitBlocking: true
        property string stateName: "unsaved_project_fixture"
        signal abortQuitAttempt()
        function beginQuitAttempt() {
            if (window.mode === "cancel" || (window.mode === "retry" && window.phase === 0)) abortQuitAttempt();
            else Qt.quit();
        }
    }
    readonly property PreForm.QuitController quit: PreForm.QuitController {
        activeQuitBlockingStates: [window.blocker]
    }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function fail(code) {
        console.error(JSON.stringify({event: "test_failure", case: "application_closer", code: code, phase: phase}));
        Qt.exit(1);
    }
    onClosing: close => {
        close.accepted = false;
        quit.attemptQuit();
    }
    Connections {
        target: window.closer
        function onClosing() {
            ++window.closingSignals;
            if (window.mode !== "hold" && window.mode !== "twice") window.close();
        }
    }
    function begin() {
        UI.UiPreferencesRegistry.embeddedServerPort = 43210;
        if (!fixture.save(closer, argument("--contract-url"))) {
            fail("qt_contract_unavailable");
            return;
        }
        if (mode === "normal") {
            Qt.quit();
        } else {
            closer.qml_relaunchPreForm();
            if (mode === "twice") closer.qml_relaunchPreForm();
        }
    }
    Timer {
        running: true
        interval: 0
        onTriggered: window.begin()
    }
    Timer {
        running: true
        interval: 150
        onTriggered: {
            if (window.mode === "hold") {
                if (window.closingSignals !== 1) { window.fail("request_signal_count"); return; }
                window.closer.CancelRelaunch();
                Qt.quit();
            } else if (window.mode === "cancel" || window.mode === "retry") {
                if (window.closingSignals !== 1 || window.quit.attemptingQuit || window.quit.state !== null) {
                    window.fail("cancel_not_propagated"); return;
                }
                window.phase = 1;
                if (window.mode === "retry") window.closer.qml_relaunchPreForm();
                else Qt.quit();
            } else if (window.mode === "twice") {
                if (window.closingSignals !== 2) { window.fail("repeated_request_signal_count"); return; }
                window.close();
            }
        }
    }
    Timer {
        running: true
        interval: 10000
        onTriggered: window.fail("timeout")
    }
}
