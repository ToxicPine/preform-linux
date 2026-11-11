import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    property var cleanup: []
    property var parentObject
    property var childObject
    property var listObject
    readonly property Component factory: Component {
        Native.MaterialCostRegistry {
            property int token: 0
            Component.onDestruction: check.cleanup.push(token)
        }
    }
    readonly property Component listFactory: Component {
        Native.MaterialCostSettingsListModel {
            property int token: 0
            Component.onDestruction: check.cleanup.push(token)
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "qml_lifecycle",
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            cleanup: cleanup}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            parentObject = factory.createObject(check, {token: 7});
            childObject = factory.createObject(parentObject, {token: 11});
            listObject = listFactory.createObject(parentObject, {token: 13});
            verify(parentObject && childObject && parentObject.token === 7 && childObject.token === 11,
                "qml_property_extension");
            verify(listObject && listObject.token === 13 && listObject.rowCount() === 0,
                "qml_list_model_extension");
            parentObject.destroy();
            parentObject = null;
            childObject = null;
            listObject = null;
            gc();
            settle.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 25
        onTriggered: {
            try {
                verify(JSON.stringify(check.cleanup.slice().sort((a, b) => a - b)) === "[7,11,13]",
                    "missing_destruction_handlers");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
