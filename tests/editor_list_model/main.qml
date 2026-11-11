import QtQuick
import QtQuick.Window
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor
import Task 1.0 as Task

Window {
    id: check
    width: 320
    height: 200
    visible: true
    readonly property Component modelComponent: Component { Editor.PrintSettingsListModel {} }
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property CommonNative.StringResult message: CommonNative.StringResult {}
    property Editor.PrintSettingsListModel model
    property Editor.PrintSettingsListModel allModel
    property QtObject retired
    property var custom
    property var task
    property var oldSelection
    property int sourceChanges: 0
    property int profileChanges: 0
    property int registryChanges: 0
    property int resets: 0
    property string phase: "initial"
    property string active
    ListView {
        id: view
        anchors.fill: parent
        model: check.phase === "delegates" ? check.model : null
        delegate: Item {
            required property Settings.PrintSetting printSetting
            height: 40
            width: 200
            Text { text: parent.printSetting.name }
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_list_model",
            code: typeof error === "string" ? error : "qml_exception", phase,
            sourceChanges, profileChanges, registryChanges, resets,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function matchesRows(expected) {
        const values = model.printSettings;
        verify(model.rowCount() === values.length && values.length === expected.length, "native_row_count");
        for (let index = 0; index < values.length; ++index) {
            verify(values[index].qml_equalTo(expected[index]), "native_row_order_and_value");
            verify(model.data(model.index(index, 0), 257) === values[index], "original_print_setting_role");
        }
        verify(model.printSettings[0] === values[0], "stable_property_wrapper_identity");
        verify(model.rowCount(model.index(0, 0)) === 0, "list_has_no_child_rows");
        verify(model.data(model.index(-1, 0), 257) === undefined, "invalid_model_index");
    }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && message.data === "", "native_profile_stored");
            verify(profileChanges > 2 && model.printSettings.length === 1, "native_registry_refreshes_rows");
            verify(allModel.rowCount() === catalog.profiles(catalog.sourceTabs[1]).length + 1
                && String(allModel.printSettings[0].id) === String(custom.id),
                "unselected_native_order_includes_custom_before_formlabs");
            matchesRows(catalog.profiles(catalog.sourceTabs[0]));
            verify(model.printSettings[0].name === "Editor list λ"
                && String(model.printSettings[0].id) === String(custom.id), "native_custom_row_value");
            retired = model.printSettings[0];
            model.selectedSourceTab = catalog.sourceTabs[1];
            verify(retired && retired.name === "Editor list λ", "published_native_row_survives_source_switch");
            model.selectedSourceTab = catalog.sourceTabs[0];
            oldSelection = model.selectedSourceTab;
            phase = "delegates";
            view.forceLayout();
            settle.start();
        } catch (error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            model = modelComponent.createObject(check);
            verify(model && model.registry === null && model.rowCount() === 0
                && model.printSettings.length === 0, "unconfigured_list_model");
            verify(model.selectedSourceTab.title === "" && model.selectedSourceTab.source === 0
                && !model.selectedSourceTab.isConfigurableSourceDir, "original_unselected_source_value");
            model.selectedSourceTabChanged.connect(() => ++sourceChanges);
            model.printSettingsChanged.connect(() => ++profileChanges);
            model.registryChanged.connect(() => ++registryChanges);
            model.modelReset.connect(() => ++resets);
            model.registry = Settings.Registry;
            matchesRows(catalog.profiles(catalog.sourceTabs[1]));
            verify(model.rowCount() > 0 && registryChanges === 1 && sourceChanges === 0,
                "unselected_registry_lists_all_profiles");
            allModel = modelComponent.createObject(check, {registry: Settings.Registry});
            verify(allModel && allModel.rowCount() === model.rowCount(), "independent_unselected_list_model");
            model.registry = Settings.Registry;
            verify(registryChanges === 1, "equivalent_registry_is_silent");
            model.selectedSourceTab = catalog.sourceTabs[1];
            matchesRows(catalog.profiles(catalog.sourceTabs[1]));
            const count = profileChanges;
            const resetCount = resets;
            model.selectedSourceTab = catalog.sourceTabs[1];
            verify(sourceChanges === 1 && profileChanges === count && resets === resetCount,
                "equivalent_source_is_silent");
            model.selectedSourceTab = "foreign";
            verify(model.selectedSourceTab.title === "" && model.selectedSourceTab.source === 0,
                "foreign_source_converts_to_original_default");
            matchesRows(catalog.profiles(catalog.sourceTabs[1]));
            custom = model.printSettings[0].qml_copyAndMakeCustom();
            custom.name = "Editor list λ";
            model.selectedSourceTab = catalog.sourceTabs[0];
            verify(model.rowCount() === 0 && model.printSettings.length === 0, "empty_custom_source");
            phase = "native_store";
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, message);
            verify(task, "native_store_task_created");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 100
        onTriggered: {
            try {
                verify(view.count === 1 && view.itemAtIndex(0)
                    && view.itemAtIndex(0).printSetting === model.printSettings[0],
                    "qt_delegate_reads_typed_native_role");
                view.currentIndex = 0;
                verify(view.currentItem.printSetting.name === "Editor list λ", "qt_current_item_identity");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                    "editor_list_preserves_project");
                model.registry = null;
                verify(model.rowCount() === 0 && model.printSettings.length === 0 && registryChanges === 2,
                    "cleared_registry_clears_rows");
                model.registry = Settings.Registry;
                verify(model.rowCount() === 1 && registryChanges === 3, "registry_rebind_retains_source_selection");
                phase = "lifetime";
                model.destroy();
                released.start();
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer released: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(model === null && retired === null, "list_owner_releases_native_profiles");
                verify(oldSelection.title === "My Settings" && oldSelection.qml_equals(catalog.sourceTabs[0]),
                    "selected_value_survives_owner");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
