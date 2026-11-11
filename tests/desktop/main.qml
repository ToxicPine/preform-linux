import QtQuick
import LibPreForm 1.0 as PreForm

Item {
    Loader { id: window; source: "qrc:/qml/MainWindowLoader.qml" }
    Timer {
        interval: 200
        repeat: true
        running: true
        onTriggered: {
            if (!window.item) return;
            for (const child of window.item.children) {
                if (!child.source || !String(child.source).endsWith("/main.qml") || child.status !== Loader.Ready) continue;
                stop();
                const args = Qt.application.arguments;
                const port = Number(args[args.indexOf("--test-port") + 1]);
                if (!PreForm.AppState.embeddedHttpServer.startServer(port, PreForm.EmbeddedHttpServer.Dialog)) {
                    console.error(JSON.stringify({event: "test_failure", case: "desktop", code: "server_start_failed"}));
                    Qt.exit(1);
                }
            }
        }
    }
}
