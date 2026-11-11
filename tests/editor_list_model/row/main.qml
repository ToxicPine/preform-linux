import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor

Window {
    id: check
    width: 1280
    height: 200
    visible: true
    readonly property Editor.PrintSettingsListModel model: Editor.PrintSettingsListModel { registry: Settings.Registry }
    property var originalRow
    property var custom
    property int edits: 0
    property int copies: 0
    property int exports: 0
    property string active
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_row",
            code: typeof error === "string" ? error : "qml_exception",
            edits, copies, exports, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function descendants(item, predicate) {
        let result = predicate(item) ? [item] : [];
        for (const child of item.children || []) result = result.concat(descendants(child, predicate));
        return result;
    }
    function clickAction(tooltip) {
        const items = descendants(originalRow, item => item.tooltip === tooltip && typeof item.clicked === "function");
        verify(items.length === 1 && items[0].visible && items[0].enabled, "original_row_action_available");
        items[0].clicked();
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            verify(model.printSettings.length > 0, "native_editor_profiles_available");
            custom = model.printSettings[0].qml_copyAndMakeCustom();
            custom.name = "Editor row λ";
            const component = Qt.createComponent("qrc:/lib/PrintSettings/Editor/qml/SelectPage/PrintSettingsListRowContents.qml");
            verify(component.status === Component.Ready, "original_editor_row_component_ready");
            originalRow = component.createObject(check.contentItem, {printSetting: custom, width: check.width, height: 40});
            verify(originalRow && originalRow.printSetting === custom, "original_editor_row_reads_native_profile");
            originalRow.editPublicFieldsRequested.connect(() => ++edits);
            originalRow.duplicateAndEditRequested.connect(() => ++copies);
            originalRow.exportRequested.connect(() => ++exports);
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 100
        onTriggered: {
            try {
                verify(descendants(originalRow, item => item.text === "Editor row λ").length > 0, "original_row_native_name");
                clickAction("Edit Print Setting");
                clickAction("Copy Print Setting");
                clickAction("Export Print Setting");
                verify(edits === 1 && copies === 1 && exports === 1, "original_editor_row_action_signals");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                    "row_actions_preserve_project_until_controller_applies");
                originalRow.destroy();
                released.start();
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer released: Timer { interval: 50; onTriggered: Qt.exit(0) }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
