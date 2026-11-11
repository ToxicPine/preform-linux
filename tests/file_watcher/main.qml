import QtQml
import PreFormLinux 1.0 as Native

QtObject {
    id: check
    property int automaticUpdates: 0
    property int manualUpdates: 0
    readonly property string sourcePath: Qt.application.arguments[Qt.application.arguments.indexOf("--test-source") + 1]
    readonly property QtObject model: QtObject { property string name: check.sourcePath }
    readonly property QtObject scene: QtObject {
        property var modelIds: ["model-a", "model-b"]
        function qml_modelIdToModel(id) { return check.model; }
    }
    readonly property Native.FileWatcher watcher: Native.FileWatcher {
        onModelFileUpdated: (ids, urls, userInvoked) => {
            try {
                check.verify(urls.length === 1, "Models sharing a source should produce one file URL");
                check.verify(decodeURIComponent(String(urls[0])) === "file://" + check.sourcePath, "Source URL changed during tracking");
                if (userInvoked) {
                    check.manualUpdates += 1;
                    check.verify(ids.length === (check.manualUpdates === 1 ? 1 : 2), "Manual reload lost model IDs");
                    return;
                }
                check.automaticUpdates += 1;
                check.verify(ids.length === 2, "File change did not include every model using the file");
                update(check.scene);
                check.verify(qml_modelOutOfDate("model-a") && qml_modelOutOfDate("model-b"), "Changed models were not marked out of date");
                modelsFinishedReloading(["model-a"]);
                check.verify(!qml_modelOutOfDate("model-a") && qml_modelOutOfDate("model-b"), "Partial reload cleared another model's status");
                modelsFinishedReloading(["model-b"]);
                check.verify(!qml_anyModelOutOfDate(), "Reload did not clear outdated status");
                if (check.automaticUpdates === 1) {
                    console.info(JSON.stringify({action: "write"}));
                } else if (check.automaticUpdates === 2) {
                    check.scene.modelIds = [];
                    update(check.scene);
                    console.info(JSON.stringify({action: "unwatched"}));
                    check.settle.start();
                } else {
                    throw new Error("Duplicate file notification after debouncing or unwatching");
                }
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
        }
    }
    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }
    readonly property Timer start: Timer {
        running: true
        interval: 1
        onTriggered: {
            try {
                check.watcher.update(check.scene);
                check.verify(!check.watcher.qml_anyModelOutOfDate(), "A fresh model started outdated");
                check.watcher.userRequestedUpdate(["model-a", "removed-model"]);
                check.watcher.userRequestedUpdateAll();
                check.verify(check.manualUpdates === 2, "Manual reload signals were not emitted");
                console.info(JSON.stringify({action: "replace"}));
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
        }
    }
    readonly property Timer settle: Timer {
        interval: 500
        onTriggered: Qt.exit(check.automaticUpdates === 2 ? 0 : 1)
    }
    readonly property Timer deadline: Timer {
        running: true
        interval: 20000
        onTriggered: {
            console.error("File watcher test timed out");
            Qt.exit(1);
        }
    }
}
