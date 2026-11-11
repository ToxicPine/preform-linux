import QtQml
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Editor.PrintSettingsListModel listModel: Editor.PrintSettingsListModel {
        registry: Settings.Registry
        selectedSourceTab: session.selectedSourceTab
    }
    property var events: []
    property string phase: "initial"
    function verify(condition, code) { if (!condition) throw code; }
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_mutations", mode: argument("--mode"), phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, events}));
        Qt.exit(1);
    }
    function take() { const result = events.join(","); events = []; return result; }
    function watch(name) { session[name].connect(() => events.push(name)); }
    function write() {
        const official = catalog.profiles(catalog.sourceTabs[1])[0];
        const custom = official.qml_copyAndMakeCustom();
        custom.name = "Saved custom λ";
        session.qml_editPublicFields(custom);
        verify(session.savePrintSetting(custom) === "" && session.isSelecting
            && session.selectedPrintSetting === custom && catalog.profiles(catalog.sourceTabs[0]).length === 0,
            "unconfigured_save_only_ends_editing");
        session.printSettingsRegistry = Settings.Registry;
        session.qml_editPublicFields(custom);
        verify(session.savePrintSetting(custom) === "" && session.isSelecting
            && catalog.profiles(catalog.sourceTabs[0]).length === 0, "save_requires_api");
        session.printSettingsApi = Settings.API;
        session.qml_selectSourceTab(session.sourceTabs[1]);
        session.qml_editPublicFields(custom);
        session.qml_applyPrintSettingOnExit(custom);
        custom.name = "Saved custom λ revised";
        take();
        phase = "save_custom";
        verify(session.savePrintSetting(custom) === "", "native_custom_save_success");
        verify(session.isSelecting && session.selectedPrintSetting === custom, "save_retains_borrowed_selection");
        verify(session.selectedSourceTab.qml_equals(session.sourceTabs[0]), "save_from_formlabs_selects_custom");
        verify(take() === "printSettingToApplyOnExitChanged,selectedSourceTabChanged,stateChanged",
            "save_notification_order");
        verify(session.customPrintSettingCountInTab === 1
            && Settings.Registry.qml_findPrintSetting(custom.id).name === custom.name
            && session.printSettingToApplyOnExit.name === custom.name && listModel.printSettings.length === 1,
            "save_updates_registry_list_and_matching_pending");
        verify(session.savePrintSetting(custom) === "" && take() === "", "equal_save_does_not_change_state_or_pending");
        session.qml_editPublicFields(custom);
        session.printSettingsApi = null;
        custom.name = "Unsaved missing API";
        verify(session.savePrintSetting(custom) === "" && session.isSelecting
            && Settings.Registry.qml_findPrintSetting(custom.id).name === "Saved custom λ revised",
            "missing_api_does_not_store_edits");
        session.printSettingsApi = Settings.API;
        const unrelated = official.qml_copyAndMakeCustom();
        unrelated.name = "Unrelated pending";
        session.qml_applyPrintSettingOnExit(unrelated);
        custom.name = "Saved custom λ";
        verify(session.savePrintSetting(custom) === ""
            && String(session.printSettingToApplyOnExit.id) === String(unrelated.id)
            && session.printSettingToApplyOnExit.name === "Unrelated pending", "save_preserves_unrelated_pending");
        phase = "save_validation_error";
        session.qml_editPublicFields(official);
        take();
        verify(session.savePrintSetting(official) !== "" && session.isEditingPublicFields
            && session.selectedPrintSetting === official && take() === "", "native_validation_error_keeps_editing");
        session.qml_cancelEditing();
        phase = "save_folder";
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_source_added");
        verify(session.sourceTabs.length === 3, "session_observes_directory_source");
        const folder = session.sourceTabs[2];
        const local = official.qml_copyAndMakeCustom();
        local.name = "Folder profile λ";
        session.qml_selectSourceTab(folder);
        session.qml_editPublicFields(local);
        session.qml_applyPrintSettingOnExit(local);
        local.name = "Folder saved λ";
        take();
        verify(session.savePrintSetting(local) === "" && session.isSelecting
            && session.selectedSourceTab.qml_equals(folder) && session.selectedPrintSetting === local,
            "folder_save_preserves_source_and_selection");
        verify(take() === "printSettingToApplyOnExitChanged,stateChanged", "folder_save_notification_order");
        verify(catalog.profiles(folder).length === 1 && catalog.profiles(folder)[0].name === "Folder saved λ"
            && catalog.profiles(catalog.sourceTabs[0]).length === 1 && session.customPrintSettingCountInTab === 1
            && listModel.printSettings.length === 1 && listModel.printSettings[0].name === "Folder saved λ",
            "folder_save_uses_separate_native_source");
        verify(catalog.syncDirectory(folder) === "" && catalog.profiles(folder)[0].name === "Folder saved λ",
            "folder_file_roundtrip");
        phase = "save_removed_folder";
        verify(catalog.removeDirectory(folder) === "", "native_source_removed");
        session.qml_editPublicFields(local);
        local.name = "Unsaved removed folder";
        take();
        verify(session.savePrintSetting(local) !== "" && session.isEditingPublicFields
            && session.printSettingToApplyOnExit.name === "Folder saved λ" && take() === "",
            "missing_directory_error_preserves_edit_and_pending");
        session.qml_cancelEditing();
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_source_restored");
        const restored = catalog.profiles(session.sourceTabs[2]);
        verify(restored.length === 1 && restored[0].name === "Folder saved λ", "failed_save_preserves_existing_file");
    }
    function erase() {
        phase = "persisted_values";
        verify(catalog.sourceTabs.length === 3, "configured_directory_survives_restart");
        const library = catalog.profiles(catalog.sourceTabs[0]);
        const folder = catalog.sourceTabs[2];
        const local = catalog.profiles(folder);
        verify(library.length === 1 && library[0].name === "Saved custom λ", "custom_value_survives_restart");
        verify(local.length === 1 && local[0].name === "Folder saved λ", "directory_value_survives_restart");
        phase = "native_source_erasure";
        verify(catalog.eraseProfile(catalog.sourceTabs[0], library[0]) === ""
            && catalog.profiles(catalog.sourceTabs[0]).length === 0 && catalog.profiles(folder).length === 1
            && listModel.printSettings.length === 0,
            "erase_custom_preserves_directory_source");
        verify(catalog.eraseProfile(folder, local[0]) === "" && catalog.profiles(folder).length === 0,
            "erase_directory_profile_and_file");
        verify(catalog.syncDirectory(folder) === "" && catalog.profiles(folder).length === 0,
            "erased_directory_stays_empty_after_sync");
    }
    function deleted() {
        phase = "persisted_erasure";
        verify(catalog.sourceTabs.length === 3 && catalog.profiles(catalog.sourceTabs[0]).length === 0
            && catalog.profiles(catalog.sourceTabs[2]).length === 0, "native_erasure_survives_restart");
    }
    onTriggered: {
        try {
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedSourceTabChanged",
                "printSettingToApplyOnExitChanged"]) watch(name);
            const active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            if (argument("--mode") === "write") write();
            else if (argument("--mode") === "erase") erase();
            else if (argument("--mode") === "verify") deleted();
            else throw "unknown_mode";
            verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                "mutations_preserve_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
