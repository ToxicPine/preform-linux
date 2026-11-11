import QtQml
import LibPreForm 1.0 as LibPreForm
import UI 1.1 as UI
import UI.Base as UI_Base

Timer {
    id: check
    interval: 20
    repeat: true
    running: true
    readonly property var registry: LibPreForm.RecentFilesRegistry
    readonly property QtObject loader: QtObject {
        property var urls: []
        property string source: ""
        function setUrls(values, origin) { urls = values; source = origin; }
    }
    readonly property UI_Base.Action openAction: UI_Base.Action {
        actionName: "open_recent"
        onTriggered: check.opens++
    }
    readonly property LibPreForm.RecentFilesMenu menu: LibPreForm.RecentFilesMenu { loadFileState: check.loader }
    property int phase: 0
    property int opens: 0
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            if (phase === 0) {
                UI.Actions.openRecentFile = openAction;
                registry.clearPaths();
                registry.addNewRecentFiles(["file:///tmp/first.form", "file:///tmp/second.form"]);
                phase = 1;
            } else if (phase === 1) {
                verify(menu.count === 4 && menu.itemAt(0).text === "/tmp/second.form"
                    && menu.itemAt(1).text === "/tmp/first.form", "original_menu_order");
                menu.itemAt(0).action.trigger(null);
                verify(opens === 1 && String(loader.urls[0]) === "file:///tmp/second.form"
                    && loader.source === "Recent Files", "original_menu_dispatch");
                menu.itemAt(3).triggered();
                verify(registry.allFilesList.length === 0, "original_menu_clear_action");
                phase = 2;
            } else if (phase === 2) {
                verify(menu.count === 2 && !menu.itemAt(1).enabled, "original_menu_empty_update");
                registry.addNewRecentFiles(["file:///tmp/first.form", "file:///tmp/first.form"]);
                phase = 3;
            } else {
                verify(menu.count === 3 && menu.itemAt(0).text === "/tmp/first.form", "original_menu_repopulation");
                menu.itemAt(0).action.trigger(null);
                verify(opens === 2 && String(loader.urls[0]) === "file:///tmp/first.form", "original_menu_repopulated_dispatch");
                Qt.exit(0);
            }
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"recent_files_menu",phase:phase,
                code:typeof error === "string" ? error : "qml_exception", line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
