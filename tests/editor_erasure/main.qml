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
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Editor.PrintSettingsListModel listModel: Editor.PrintSettingsListModel {
        registry: Settings.Registry
        selectedSourceTab: session.selectedSourceTab
    }
    property var events: []
    property string phase: "initial"
    function verify(condition, code) { if (!condition) throw code; }
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function take() { const result = events.join(","); events = []; return result; }
    function watch(name) { session[name].connect(() => events.push(name)); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_erasure", phase, mode: argument("--mode"),
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, events}));
        Qt.exit(1);
    }
    function run() {
        const official = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
            versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
        verify(official && resolver.error === "" && official.source === 0, "native_form4_material_profile");
        const first = official.qml_copyAndMakeCustom();
        first.name = "First editor erase λ";
        session.qml_editPublicFields(first);
        session.qml_applyPrintSettingOnExit(first);
        take();
        verify(session.erasePrintSetting(first) === "" && session.isEditingPublicFields
            && session.selectedPrintSetting === first && String(session.printSettingToApplyOnExit.id) === String(first.id)
            && take() === "", "unconfigured_erase_is_noop");
        session.printSettingsRegistry = Settings.Registry;
        session.printSettingsApi = Settings.API;
        phase = "public_layer_edit";
        const fields = first.publicFields;
        const layer = Array.from(fields).find(field => field.key === "layer_thickness");
        verify(layer, "native_layer_field_available");
        const thickness = layer.value;
        thickness.doubleValue = 0.05;
        layer.value = thickness;
        first.qml_setPublicFields(fields);
        verify(first.layerThicknessAsDouble === 0.05 && official.layerThicknessAsDouble === 0.1
            && first.baseLayerThicknessAsString === official.layerThicknessAsString,
            "edited_layer_retains_distinct_base_material_identity");
        verify(session.savePrintSetting(first) === "", "native_custom_saved");
        session.qml_editPublicFields(first);
        session.qml_applyPrintSettingOnExit(first);
        const held = session.printSettingToApplyOnExit;
        session.printSettingsApi = null;
        take();
        verify(session.erasePrintSetting(null) === "" && take() === "" && session.isEditingPublicFields,
            "null_erase_is_noop");
        phase = "matching_pending";
        verify(session.erasePrintSetting(first) === "", "erase_does_not_require_api");
        const fallback = session.printSettingToApplyOnExit;
        verify(fallback && fallback.source === 0 && fallback.versionedMaterialCode === official.versionedMaterialCode
            && typeof fallback.layerThicknessAsString === "string" && fallback.layerThicknessAsString.length > 0
            && fallback.layerThicknessAsString === official.baseLayerThicknessAsString
            && fallback.qml_equalTo(Settings.Registry.qml_findPrintSetting(fallback.id)),
            "pending_replaced_by_genuine_native_material_default");
        verify(session.selectedPrintSetting === null && session.selectedAlgorithmProfile === null
            && session.isEditingPublicFields && !session.isSelecting, "erase_clears_selection_without_changing_state");
        verify(take() === "printSettingToApplyOnExitChanged,selectedPrintSettingChanged", "erase_notification_order");
        verify(held.name === "First editor erase λ" && String(held.id) === String(first.id)
            && session.customPrintSettingCountInTab === 0 && listModel.printSettings.length === 0,
            "erase_preserves_published_snapshot_and_refreshes_models");
        session.qml_cancelEditing();
        verify(take() === "stateChanged", "cancel_after_erase_only_changes_state");
        phase = "unrelated_pending";
        session.printSettingsApi = Settings.API;
        const second = official.qml_copyAndMakeCustom();
        second.name = "Second editor erase λ";
        const third = official.qml_copyAndMakeCustom();
        third.name = "Third editor erase λ";
        verify(session.savePrintSetting(second) === "" && session.savePrintSetting(third) === "", "native_custom_pair_saved");
        session.qml_editPublicFields(third);
        session.qml_applyPrintSettingOnExit(third);
        take();
        verify(session.erasePrintSetting(second) === "" && session.selectedPrintSetting === null
            && session.isEditingPublicFields && String(session.printSettingToApplyOnExit.id) === String(third.id)
            && take() === "selectedPrintSettingChanged", "erase_clears_unrelated_selection_and_preserves_pending");
        phase = "native_failure";
        session.qml_editPublicFields(third);
        take();
        verify(session.erasePrintSetting(official) !== "" && session.isEditingPublicFields
            && session.selectedPrintSetting === third && String(session.printSettingToApplyOnExit.id) === String(third.id)
            && take() === "", "native_erase_error_preserves_state_selection_pending");
        session.qml_cancelEditing();
        session.qml_applyPrintSettingOnExit(null);
        take();
        verify(session.erasePrintSetting(third) === "" && session.printSettingToApplyOnExit === null
            && session.isSelecting && take() === "", "erase_without_pending_does_not_create_default");
        phase = "directory_failure";
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_added");
        const folder = session.sourceTabs[2];
        const local = official.qml_copyAndMakeCustom();
        local.name = "Folder erase λ";
        session.qml_selectSourceTab(folder);
        verify(session.savePrintSetting(local) === "", "native_directory_profile_saved");
        session.qml_editPublicFields(local);
        session.qml_applyPrintSettingOnExit(local);
        verify(catalog.removeDirectory(folder) === "", "native_directory_removed");
        take();
        verify(session.erasePrintSetting(local) !== "" && session.selectedPrintSetting === local
            && session.isEditingPublicFields && session.printSettingToApplyOnExit.name === "Folder erase λ"
            && take() === "", "failed_erase_does_not_commit_precomputed_replacement");
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_restored");
        phase = "directory_success";
        take();
        verify(session.erasePrintSetting(local) === "", "native_directory_profile_erased");
        verify(session.selectedSourceTab.qml_equals(folder) && session.selectedPrintSetting === null
            && session.isEditingPublicFields && session.printSettingToApplyOnExit.source === 0
            && catalog.profiles(folder).length === 0 && listModel.printSettings.length === 0,
            "directory_erase_preserves_source_and_uses_native_replacement");
        verify(take() === "printSettingToApplyOnExitChanged,selectedPrintSettingChanged", "directory_erase_notification_order");
    }
    onTriggered: {
        try {
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedAlgorithmProfileChanged",
                "selectedSourceTabChanged", "printSettingToApplyOnExitChanged"]) watch(name);
            const active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            if (argument("--mode") === "erase") run();
            else if (argument("--mode") === "verify") {
                verify(catalog.sourceTabs.length === 3 && catalog.profiles(catalog.sourceTabs[0]).length === 0
                    && catalog.profiles(catalog.sourceTabs[2]).length === 0, "controller_erasure_survives_sdk_restart");
            } else throw "unknown_mode";
            verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                "editor_erasure_preserves_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
