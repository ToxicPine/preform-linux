import QtQuick
import QtQuick.Window
import QtWebEngine

Window {
    id: window
    width: 640
    height: 480
    visible: true

    WebEngineView {
        id: browser
        anchors.fill: parent

        Component.onCompleted: loadHtml("<!doctype html><title>PreForm Linux browser check</title>"
            + "<body style='background:#c9f5d5'><p id='probe'>Embedded Chromium is running</p></body>")

        onLoadingChanged: info => {
            if (info.status === WebEngineView.LoadFailedStatus) {
                console.error(info.errorString);
                Qt.exit(1);
            } else if (info.status === WebEngineView.LoadSucceededStatus) {
                runJavaScript("document.getElementById('probe').textContent", result => {
                    if (result !== "Embedded Chromium is running") {
                        console.error("Embedded browser JavaScript check failed");
                        Qt.exit(1);
                        return;
                    }
                    // Allow the loaded page to reach Qt's scene graph.
                    finish.start();
                });
            }
        }
    }

    Timer {
        id: finish
        interval: 500
        onTriggered: Qt.exit(0)
    }

    Timer {
        interval: 30000
        running: true
        onTriggered: {
            console.error("Embedded browser check timed out");
            Qt.exit(1);
        }
    }
}
