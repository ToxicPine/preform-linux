import QtQuick
import QtQuick.Window
import UI.Settings 1.0 as Settings

Window {
    id: window
    width: 800
    height: 680
    visible: true
    Settings.OmahaUpdaterView {
        id: panel
        anchors.fill: parent
    }
    Timer {
        running: true
        interval: 500
        onTriggered: {
            panel.checkOnActivate();
            panel.actOnLeave(false);
            const stateIndex = Qt.application.arguments.indexOf("--test-panel-state");
            const expected = stateIndex < 0 ? "disabled" : Qt.application.arguments[stateIndex + 1];
            if (panel.controller.updateState !== expected) {
                console.error(JSON.stringify({event: "test_failure", case: "updater_panel", code: "state_mismatch", expected: expected, actual: panel.controller.updateState}));
                Qt.exit(1);
                return;
            }
            const index = Qt.application.arguments.indexOf("--preview");
            if (index < 0) {
                Qt.exit(0);
                return;
            }
            window.contentItem.grabToImage(function(result) {
                if (!result.saveToFile(Qt.application.arguments[index + 1])) {
                    console.error(JSON.stringify({event: "test_failure", case: "updater_panel", code: "preview_save_failed"}));
                    Qt.exit(1);
                    return;
                }
                Qt.exit(0);
            });
        }
    }
}
