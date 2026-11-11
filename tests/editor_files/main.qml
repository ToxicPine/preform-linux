import QtQml
import PrintSettings 1.0 as Settings
import LibPreForm.Native 1.0 as Native
import NativeEditorFilesFixture 1.0 as Fixtures

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Fixtures.DesktopFixture desktop: Fixtures.DesktopFixture {}
    property string phase: "initial"
    property var events: []
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function path(name) { return argument("--test-root") + name; }
    function verify(condition, code) { if (!condition) throw code; }
    function exposure(profile) { return Array.from(profile.publicFields).find(field => field.key === "model_fill_exposure_mJpcm2").value; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_files",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,events,
            opened:Array.from(desktop.opened, value => String(value))}));
        Qt.exit(1);
    }
    onTriggered: {
      try {
        const mine = catalog.sourceTabs[0], officialTab = catalog.sourceTabs[1];
        const folderUrl = path("library%20%CE%BB");
        if (argument("--mode") === "verify") {
            phase = "reload";
            verify(catalog.sourceTabs.length === 2 && catalog.profiles(mine).length === 1
                && catalog.profiles(mine)[0].name === "Export source λ" && exposure(catalog.profiles(mine)[0]) === 60,
                "source_removal_and_exports_persist_without_mutating_library");
            session.printSettingsRegistry = Settings.Registry;
            session.printSettingsApi = Settings.API;
            const normal = path("normal%20%CE%B1.fps"), cleared = path("cleared%20%CE%B2.fps");
            verify(session.qml_getImportErrorMessage(normal) === "" && !session.qml_doesPrintSettingConflict(normal)
                && session.qml_getImportErrorMessage(cleared) === "" && session.qml_doesPrintSettingConflict(cleared),
                "native_reload_distinguishes_preserved_and_cleared_public_fields");
            Qt.exit(0); return;
        }
        phase = "unconfigured";
        verify(session.qml_addConfigurableSourceDir(folderUrl) === "Not initialized", "unconfigured_add_reports_original_diagnostic");
        verify(session.syncSourceTab(mine) === "" && session.removeSourceTab(officialTab) === ""
            && session.syncSourceTab({}) === "" && session.removeSourceTab(null) === ""
            && desktop.remove(session, mine, true) === "" && desktop.remove(session, mine, false) === "",
            "builtin_invalid_and_null_source_actions_are_noops");
        session.qml_openSourceTab(mine);
        session.qml_openSourceTab(officialTab);
        session.qml_openSourceTab({});
        verify(desktop.opened.length === 0, "builtin_sources_do_not_open_desktop_folders");
        verify(session.exportPrintSetting(path("null.fps"), null) === ""
            && session.exportPrintSettingClearingPublicFields(path("null.fps"), null) === "", "null_exports_are_noops");
        session.printSettingsRegistry = Settings.Registry;
        session.printSettingsApi = Settings.API;
        phase = "source_actions";
        verify(session.qml_addConfigurableSourceDir(folderUrl) === "", "native_source_directory_added");
        verify(session.qml_addConfigurableSourceDir("https://invalid.example/folder") !== "", "nonlocal_source_is_a_soft_error");
        const folder = session.sourceTabs[2];
        session.qml_openSourceTab(folder);
        verify(desktop.opened.length === 1 && String(desktop.opened[0]) === String(Qt.resolvedUrl(folderUrl)), "source_opens_absolute_local_url_through_qt");
        const official = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
        verify(official && resolver.error === "", "native_material_profile");
        const source = official.qml_copyAndMakeCustom();
        source.name = "Export source λ";
        source.description = "Independent export snapshot";
        const fields = source.publicFields;
        fields.find(field => field.key === "model_fill_exposure_mJpcm2").value = 60;
        source.qml_setPublicFields(fields);
        verify(catalog.storeProfile(mine, source) === "", "native_source_profile_saved");
        session.qml_editPublicFields(source);
        session.qml_applyPrintSettingOnExit(source);
        for (const name of ["stateChanged","selectedPrintSettingChanged","selectedSourceTabChanged","printSettingToApplyOnExitChanged"])
            session[name].connect(() => events.push(name));
        const active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
        phase = "export";
        verify(session.exportPrintSetting(path("normal%20%CE%B1.fps"), source) === ""
            && session.exportPrintSettingClearingPublicFields(path("cleared%20%CE%B2.fps"), source) === "", "native_normal_and_cleared_exports");
        verify(exposure(source) === 60 && exposure(session.printSettingToApplyOnExit) === 60
            && exposure(Settings.Registry.qml_findPrintSetting(source.id)) === 60 && events.length === 0,
            "cleared_export_preserves_input_pending_and_library");
        verify(session.exportPrintSetting(path("missing/file.fps"), source) !== ""
            && session.exportPrintSettingClearingPublicFields("https://invalid.example/file.fps", source) !== "",
            "native_export_errors_are_returned");
        phase = "sync";
        const local = official.qml_copyAndMakeCustom();
        local.name = "External folder profile";
        verify(session.exportPrintSetting(path("library%20%CE%BB/external.fps"), local) === ""
            && session.syncSourceTab(folder) === "" && catalog.profiles(folder).length === 1
            && catalog.profiles(folder)[0].name === "External folder profile", "source_sync_reads_real_fps");
        session.qml_selectSourceTab(folder);
        events = [];
        phase = "remove";
        verify(session.removeSourceTab(folder) === "" && session.sourceTabs.length === 2
            && session.selectedSourceTab.qml_equals(folder) && session.isEditingPublicFields
            && session.selectedPrintSetting === source && events.length === 0, "removing_selected_source_preserves_editor_state");
        verify(session.syncSourceTab(folder) !== "", "removed_directory_sync_reports_native_error");
        verify(session.qml_addConfigurableSourceDir(folderUrl) === "" && desktop.remove(session, session.sourceTabs[2], false) === ""
            && session.sourceTabs.length === 2, "typed_source_pointer_removal_uses_same_native_registry");
        verify(exposure(source) === 60 && exposure(session.printSettingToApplyOnExit) === 60
            && JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
            "file_operations_preserve_profile_and_active_project");
        Qt.exit(0);
      } catch(error) {fail(error);}
    }
}
