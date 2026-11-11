import QtQml
import PrintSettings 1.0 as Settings
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property var events: []
    property bool clearCacheOnChange: false
    property int cacheClears: 0
    property string phase: "initial"
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function verify(condition, code) { if (!condition) throw code; }
    function take() { const result = events.join(","); events = []; return result; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_import", phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, events}));
        Qt.exit(1);
    }
    function exported(path, profile) { verify(catalog.exportProfile(path, profile) === "", "native_fps_export"); }
    function copy(profile, name) { const result = profile.qml_copyAndMakeCustom(); result.name = name; return result; }
    onTriggered: {
        try {
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedSourceTabChanged",
                "printSettingToApplyOnExitChanged"]) session[name].connect(() => events.push(name));
            session.customPrintSettingCountInTabChanged.connect(() => {
                if (clearCacheOnChange) {
                    clearCacheOnChange = false;
                    ++cacheClears;
                    session.qml_clearImportCache();
                }
            });
            const active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            const fileA = argument("--file-a"), fileB = argument("--file-b"), missing = argument("--missing");
            if (argument("--mode") === "verify") {
                verify(catalog.sourceTabs.length === 3, "import_directory_configuration_persists");
                const mine = catalog.profiles(catalog.sourceTabs[0]);
                const folder = catalog.profiles(catalog.sourceTabs[2]);
                verify(mine.some(profile => profile.name === "Repaired cached file λ")
                    && mine.some(profile => profile.name === "Second import β")
                    && folder.length === 2 && folder.every(profile => profile.name === "Folder import γ"), "import_values_survive_sdk_restart");
                verify(mine.filter(profile => profile.name === "Repaired cached file λ").length === 3,
                    "imported_copies_survive_sdk_restart");
                Qt.exit(0);
                return;
            }
            verify(session.qml_getImportErrorMessage(missing) === "" && session.qml_getImportKnobWarnings(missing).length === 0
                && session.importPrintSetting(missing) === "" && session.importAsCopy(missing) === "", "unconfigured_import_is_noop");
            session.printSettingsRegistry = Settings.Registry;
            session.printSettingsApi = Settings.API;
            const official = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            verify(official && resolver.error === "", "native_material_profile");
            if (argument("--mode") === "prepare") {
                exported(argument("--fixture"), official);
                Qt.exit(0);
                return;
            }
            const first = copy(official, "First import α"), second = copy(official, "Second import β");
            exported(fileA, first);
            exported(fileB, second);
            phase = "successful_cache";
            verify(session.qml_getImportErrorMessage(fileA) === "", "valid_native_fps_load");
            verify(session.qml_getImportKnobWarnings(fileA).length === 0, "valid_fps_native_diagnostics");
            first.name = "Revised file α";
            exported(fileA, first);
            session.printSettingsApi = null;
            verify(session.qml_getImportErrorMessage(fileA) === "" && session.qml_getImportKnobWarnings(fileA).length === 0,
                "unbound_api_diagnostics_are_empty");
            session.printSettingsApi = Settings.API;
            session.printSettingsRegistry = null;
            verify(session.qml_getImportErrorMessage(fileA) === "" && session.qml_getImportKnobWarnings(fileA).length === 0,
                "unbound_registry_diagnostics_are_empty");
            session.printSettingsRegistry = Settings.Registry;
            session.qml_editPublicFields(second);
            session.qml_applyPrintSettingOnExit(second);
            take();
            clearCacheOnChange = true;
            verify(session.importPrintSetting(fileA) === "" && Settings.Registry.qml_findPrintSetting(first.id).name === "First import α",
                "same_path_uses_cached_native_value");
            verify(cacheClears === 1, "import_snapshot_survives_reentrant_cache_clear");
            verify(session.isEditingPublicFields && session.selectedPrintSetting === second
                && session.printSettingToApplyOnExit.name === "Second import β" && take() === "",
                "import_preserves_state_selection_and_pending");
            phase = "single_entry_eviction";
            verify(session.qml_getImportErrorMessage(fileB) === "" && session.importPrintSetting(fileB) === "",
                "second_native_profile_imported");
            verify(session.importPrintSetting(fileA) === "" && Settings.Registry.qml_findPrintSetting(first.id).name === "Revised file α",
                "switching_paths_evicts_previous_cache_entry");
            phase = "cached_failure";
            const error = session.qml_getImportErrorMessage(missing);
            verify(error.length > 0 && session.qml_getImportKnobWarnings(missing).length === 0, "native_missing_file_diagnostic");
            first.name = "Repaired cached file λ";
            exported(missing, first);
            verify(session.qml_getImportErrorMessage(missing) === error && session.importPrintSetting(missing) === error
                && session.importAsCopy(missing) === error
                && Settings.Registry.qml_findPrintSetting(first.id).name === "Revised file α", "failure_is_cached_after_file_repair");
            session.qml_clearImportCache();
            session.qml_clearImportCache();
            verify(session.qml_getImportErrorMessage(missing) === "" && session.importPrintSetting(missing) === ""
                && Settings.Registry.qml_findPrintSetting(first.id).name === "Repaired cached file λ", "explicit_clear_reloads_repaired_file");
            phase = "import_as_copy";
            const mine = session.sourceTabs[0];
            const beforeCopies = catalog.profiles(mine).map(profile => String(profile.id));
            take();
            clearCacheOnChange = true;
            verify(session.importAsCopy(missing) === "" && cacheClears === 2
                && session.importAsCopy(missing) === "", "native_import_copies_survive_cache_clear");
            const copies = catalog.profiles(mine).filter(profile => !beforeCopies.includes(String(profile.id)));
            verify(copies.length === 2 && copies.every(profile => profile.source === 1 && profile.name === "Repaired cached file λ")
                && String(copies[0].id) !== String(copies[1].id)
                && copies.every(profile => profile.version === first.version), "each_copy_has_a_distinct_native_uuid_and_preserved_metadata");
            verify(session.importPrintSetting(missing) === "" && Settings.Registry.qml_findPrintSetting(first.id).name === "Repaired cached file λ"
                && session.isEditingPublicFields && session.selectedPrintSetting === second
                && session.printSettingToApplyOnExit.name === "Second import β" && take() === "",
                "copy_does_not_mutate_cached_profile_or_editor_state");
            const beforeOfficialCopy = catalog.profiles(mine).map(profile => String(profile.id));
            verify(session.importAsCopy(argument("--fixture")) === "", "official_fps_can_be_imported_as_custom");
            const officialCopies = catalog.profiles(mine).filter(profile => !beforeOfficialCopy.includes(String(profile.id)));
            verify(officialCopies.length === 1 && officialCopies[0].source === 1
                && String(officialCopies[0].id) !== String(official.id) && officialCopies[0].name === official.name
                && Settings.Registry.qml_findPrintSetting(official.id).qml_equalTo(official),
                "official_copy_preserves_original_library_profile");
            phase = "malformed_input";
            verify(session.qml_getImportErrorMessage(argument("--corrupt")).length > 0
                && session.qml_getImportKnobWarnings(argument("--corrupt")).length === 0, "native_malformed_file_diagnostic");
            verify(session.qml_getImportErrorMessage("https://invalid.example/profile.fps").length > 0,
                "nonlocal_url_uses_native_empty_local_path_error");
            phase = "native_schema_validation";
            verify(session.qml_getImportErrorMessage(argument("--newer")).length > 0
                && session.qml_getImportKnobWarnings(argument("--newer")).length === 0,
                "newer_schema_is_a_native_load_error");
            verify(session.qml_getImportErrorMessage(argument("--invalid-value")).includes("model_fill_exposure_mJpcm2")
                && session.qml_getImportKnobWarnings(argument("--invalid-value")).length === 0,
                "invalid_public_field_is_a_native_load_error");
            verify(session.qml_getImportErrorMessage(argument("--unknown-field")) === ""
                && session.qml_getImportKnobWarnings(argument("--unknown-field")).length === 0,
                "unknown_public_field_is_accepted_without_invented_warnings");
            phase = "directory_import";
            verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_added");
            const folder = session.sourceTabs[2];
            session.qml_selectSourceTab(folder);
            const local = copy(official, "Folder import γ");
            exported(argument("--file-c"), local);
            take();
            verify(session.importPrintSetting(argument("--file-c")) === "" && session.selectedSourceTab.qml_equals(folder)
                && catalog.profiles(folder).length === 1 && catalog.profiles(folder)[0].name === "Folder import γ"
                && take() === "", "import_targets_current_directory_without_changing_editor_state");
            verify(session.importAsCopy(argument("--file-c")) === "" && session.selectedSourceTab.qml_equals(folder)
                && catalog.profiles(folder).length === 2 && catalog.profiles(folder).every(profile => profile.name === "Folder import γ")
                && take() === "", "copy_is_stored_in_the_selected_directory");
            verify(catalog.removeDirectory(folder) === "", "native_directory_removed");
            take();
            verify(session.importPrintSetting(argument("--file-c")) !== "" && session.importAsCopy(argument("--file-c")) !== ""
                && session.isEditingPublicFields
                && session.selectedPrintSetting === second && take() === "", "native_import_store_error_preserves_state");
            verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_restored");
            phase = "cache_lifetime";
            session.qml_clearImportCache();
            verify(catalog.profiles(folder)[0].name === "Folder import γ"
                && Settings.Registry.qml_findPrintSetting(first.id).name === "Repaired cached file λ",
                "clearing_cache_preserves_native_stored_values");
            verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                "fps_import_preserves_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
