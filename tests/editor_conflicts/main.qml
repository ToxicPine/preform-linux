import QtQml
import PrintSettings 1.0 as Settings
import LibPreForm.Native 1.0 as Native
import NativeEditorConflictFixture 1.0 as Fixtures

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Fixtures.MaterialFixture fixture: Fixtures.MaterialFixture {}
    property string phase: "initial"
    property var events: []
    property var lastContent: null
    property string lastFile: ""
    property int lastExpected: -1
    property int lastActual: -1
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function file(name) { return argument("--fixture-root") + name + ".fps"; }
    function verify(condition, code) { if (!condition) throw code; }
    function fields(content) {
        const result = {};
        for (const name of ["title", "message", "firstKeepLabel", "secondKeepLabel", "firstKeepOverwritesLibrary",
            "firstKeepResolution", "secondKeepResolution", "dismissResolution", "remainingConflicts"]) result[name] = content[name];
        return result;
    }
    function empty(content) {
        return content.title === "" && content.message === "" && content.firstKeepLabel === "" && content.secondKeepLabel === ""
            && content.firstKeepOverwritesLibrary === false && content.remainingConflicts === 0
            && content.firstKeepResolution === 0 && content.secondKeepResolution === 0 && content.dismissResolution === 2;
    }
    function kind(name, expected) {
        lastFile = name;
        lastExpected = expected;
        const error = session.qml_getImportErrorMessage(file(name));
        verify(error === "", "conflict_fixture_load_" + name);
        const actual = session.qml_getImportConflictType(file(name));
        lastActual = actual;
        verify(actual === expected, "conflict_classification_" + name);
    }
    function modifiedCopy(profile) {
        return profile.source === 1
            && JSON.stringify(Array.from(profile.baseMaterial.material_Scene.identifier_requiredCapabilities)) === '["MorpferFuture"]'
            && Array.from(profile.publicFields).some(field => field.key === "model_fill_exposure_mJpcm2" && field.value === 60.0);
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_conflicts", phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            events, fixtureCode: fixture.error, lastFile, lastExpected, lastActual, content: lastContent ? fields(lastContent) : null}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const mine = catalog.sourceTabs[0];
            if (argument("--mode") === "prepare") {
                const official = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                    versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
                verify(official && resolver.error === "", "native_material_profile");
                const custom = official.qml_copyAndMakeCustom();
                custom.name = "Conflict library λ";
                custom.description = "Original library description";
                verify(catalog.storeProfile(mine, custom) === "" && catalog.exportProfile(file("custom"), custom) === ""
                    && catalog.exportProfile(file("official"), official) === "", "native_conflict_fixture_export");
                const capabilities = resolver.copyProfileForImport(official);
                verify(capabilities && fixture.change(capabilities, ["MorpferFuture"], ""), "native_capability_variant_constructed");
                verify(JSON.stringify(Array.from(capabilities.baseMaterial.material_Scene.identifier_requiredCapabilities)) === '["MorpferFuture"]', "native_capability_variant_value");
                verify(catalog.exportProfile(file("capabilities"), capabilities) === "", "native_capability_variant_export");
                const unknown = resolver.copyProfileForImport(official);
                verify(unknown && fixture.change(unknown, [], "MORPFER_UNKNOWN")
                    && unknown.printSettingCode === "MORPFER_UNKNOWN"
                    && catalog.exportProfile(file("unknown"), unknown) === "", "native_unknown_code_variant_export");
                Qt.exit(0);
                return;
            }
            if (argument("--mode") === "verify") {
                const stored = catalog.profiles(mine);
                verify(stored.length === 2 && stored.some(profile => profile.name === "Conflict library λ"
                    && profile.description === "Original library description")
                    && stored.filter(modifiedCopy).length === 1, "queries_and_copy_preserve_persisted_values");
                Qt.exit(0);
                return;
            }
            const active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            phase = "defaults";
            lastContent = session.qml_getImportConflictContent(file("missing"));
            verify(empty(lastContent) && !session.qml_doesPrintSettingConflict(file("missing"))
                && session.qml_getImportConflictType(file("missing")) === Native.PrintSettingsEditorSession.NoConflict,
                "unconfigured_conflict_defaults");
            verify(fixture.discard(session, file("missing")), "unconfigured_qt_queries_without_return_storage");
            session.printSettingsRegistry = Settings.Registry;
            session.printSettingsApi = Settings.API;
            verify(fixture.discard(session, file("custom-changed")), "qt_queries_without_return_storage");
            lastContent = session.qml_getImportConflictContent(file("corrupt"));
            verify(empty(lastContent) && !session.qml_doesPrintSettingConflict(file("corrupt"))
                && session.qml_getImportConflictType(file("corrupt")) === 0
                && session.qml_getImportErrorMessage(file("corrupt")).length > 0, "load_error_conflict_defaults");
            session.printSettingsApi = null;
            verify(empty(session.qml_getImportConflictContent(file("custom-changed")))
                && !session.qml_doesPrintSettingConflict(file("custom-changed"))
                && session.qml_getImportConflictType(file("custom-changed")) === 0, "unbound_api_conflict_defaults");
            session.printSettingsApi = Settings.API;
            session.printSettingsRegistry = null;
            verify(empty(session.qml_getImportConflictContent(file("custom-changed")))
                && !session.qml_doesPrintSettingConflict(file("custom-changed"))
                && session.qml_getImportConflictType(file("custom-changed")) === 0, "unbound_registry_conflict_defaults");
            session.printSettingsRegistry = Settings.Registry;
            const stored = catalog.profiles(mine)[0];
            session.qml_editPublicFields(stored);
            session.qml_applyPrintSettingOnExit(stored);
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedSourceTabChanged",
                "printSettingToApplyOnExitChanged"]) session[name].connect(() => events.push(name));
            phase = "custom";
            kind("custom", Native.PrintSettingsEditorSession.NoConflict);
            verify(!session.qml_doesPrintSettingConflict(file("custom")), "identical_custom_value_is_not_a_conflict");
            kind("custom-new", Native.PrintSettingsEditorSession.NoConflict);
            verify(!session.qml_doesPrintSettingConflict(file("custom-new")), "unknown_custom_uuid_is_not_a_conflict");
            kind("custom-changed", Native.PrintSettingsEditorSession.GenericConflict);
            verify(session.qml_doesPrintSettingConflict(file("custom-changed")), "changed_custom_metadata_conflicts");
            kind("custom-newer", Native.PrintSettingsEditorSession.GenericConflict);
            phase = "typed_content";
            const incoming = Settings.Registry.qml_findPrintSetting(stored.id);
            incoming.description = "Incoming file description";
            const expected = Settings.Registry.qml_makeImportConflictContent(incoming, file("custom-changed"));
            lastContent = session.qml_getImportConflictContent(file("custom-changed"));
            verify(JSON.stringify(fields(lastContent)) === JSON.stringify(fields(expected)) && lastContent.title.length > 0
                && lastContent.message.length > 0 && lastContent.firstKeepLabel.length > 0
                && lastContent.secondKeepLabel.length > 0, "original_native_dialog_fields_and_resolutions");
            const retained = JSON.stringify(fields(lastContent));
            session.qml_clearImportCache();
            gc();
            verify(JSON.stringify(fields(lastContent)) === retained, "typed_dialog_value_survives_cache_clear");
            phase = "built_in";
            kind("official", Native.PrintSettingsEditorSession.MaterialBasedExactMatch);
            kind("official-renamed", Native.PrintSettingsEditorSession.MaterialBasedExactMatch);
            kind("official-version", Native.PrintSettingsEditorSession.MaterialBasedVersionConflict);
            kind("official-content", Native.PrintSettingsEditorSession.MaterialBasedContentConflict);
            phase = "capabilities";
            kind("capabilities", Native.PrintSettingsEditorSession.MaterialBasedExactMatch);
            kind("capabilities-version", Native.PrintSettingsEditorSession.MaterialBasedVersionConflict);
            kind("unknown", Native.PrintSettingsEditorSession.MaterialBasedUnknown);
            verify(empty(session.qml_getImportConflictContent(file("unknown"))), "unknown_builtin_has_no_generic_dialog");
            kind("capabilities-content", Native.PrintSettingsEditorSession.MaterialBasedContentConflict);
            verify(session.importAsCopy(file("capabilities-content")) === ""
                && catalog.profiles(mine).filter(modifiedCopy).length === 1,
                "classification_preserves_cached_capabilities_and_public_overrides");
            phase = "source_independence";
            verify(catalog.addDirectory(argument("--fixture-root") + "library%20%CE%BB") === "", "empty_directory_added");
            session.qml_selectSourceTab(session.sourceTabs[2]);
            events = [];
            kind("custom-changed", Native.PrintSettingsEditorSession.GenericConflict);
            verify(session.qml_doesPrintSettingConflict(file("custom-changed")), "conflict_lookup_is_registry_wide");
            lastContent = session.qml_getImportConflictContent(file("custom-changed"));
            verify(JSON.stringify(fields(lastContent)) === retained && events.length === 0
                && session.isEditingPublicFields && session.selectedPrintSetting === stored
                && String(session.printSettingToApplyOnExit.id) === String(stored.id), "queries_preserve_editor_selection_and_pending");
            verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                "queries_preserve_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
