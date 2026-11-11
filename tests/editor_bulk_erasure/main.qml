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
    property bool removeAfterDelete: false
    property var folderTab
    property int countChanges: 0
    property string callbackFailure: ""
    property string active
    property var failureIds
    property string failurePendingId
    property QtObject failureProfile
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function verify(condition, code) { if (!condition) throw code; }
    function take() { const result = events.join(","); events = []; return result; }
    function watch(name) { session[name].connect(() => events.push(name)); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_bulk_erasure", phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, events, countChanges, callbackFailure}));
        Qt.exit(1);
    }
    function copy(profile, name) { const value = profile.qml_copyAndMakeCustom(); value.name = name; return value; }
    function run() {
        const official = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
            versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
        verify(official && resolver.error === "", "native_material_profile");
        session.qml_editPublicFields(official);
        take();
        verify(session.eraseCustomPrintSettings([]).length === 0 && session.isEditingPublicFields
            && session.selectedPrintSetting === official && take() === "", "unconfigured_empty_bulk_noop");
        session.printSettingsRegistry = Settings.Registry;
        session.printSettingsApi = Settings.API;
        const mine = [];
        for (let i = 0; i < 4; ++i) {
            const value = copy(official, "Library bulk " + i);
            verify(session.savePrintSetting(value) === "", "native_custom_fixture_saved");
            mine.push(value);
        }
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_added");
        folderTab = session.sourceTabs[2];
        session.qml_selectSourceTab(folderTab);
        for (let i = 0; i < 4; ++i) verify(session.savePrintSetting(copy(official, "Folder bulk " + i)) === "",
            "native_directory_fixture_saved");
        const local = catalog.profiles(folderTab);
        const unknown = copy(official, "Unknown UUID");
        phase = "filtering";
        session.qml_selectSourceTab(session.sourceTabs[0]);
        session.qml_editPublicFields(mine[1]);
        session.qml_applyPrintSettingOnExit(mine[0]);
        session.printSettingsApi = null;
        take();
        verify(session.eraseCustomPrintSettings([]).length === 0
            && session.eraseCustomPrintSettings([unknown.id, official.id, local[0].id]).length === 0
            && session.selectedPrintSetting === mine[1] && session.isEditingPublicFields && take() === "",
            "empty_unknown_readonly_and_foreign_source_ids_are_noop");
        phase = "subset_matching";
        verify(session.eraseCustomPrintSettings([mine[0].id, mine[0].id, unknown.id, official.id, local[0].id]).length === 0,
            "deduplicated_native_subset_erased");
        verify(session.customPrintSettingCountInTab === 3 && listModel.printSettings.length === 3
            && catalog.profiles(folderTab).length === 4 && session.printSettingToApplyOnExit.source === 0
            && session.selectedPrintSetting === null && session.isEditingPublicFields
            && take() === "printSettingToApplyOnExitChanged,selectedPrintSettingChanged",
            "subset_scope_replacement_selection_and_state");
        phase = "subset_unrelated";
        session.qml_editPublicFields(mine[1]);
        session.qml_applyPrintSettingOnExit(mine[2]);
        take();
        verify(session.eraseCustomPrintSettings([mine[1].id]).length === 0
            && String(session.printSettingToApplyOnExit.id) === String(mine[2].id)
            && session.customPrintSettingCountInTab === 2 && take() === "selectedPrintSettingChanged",
            "subset_preserves_unrelated_pending");
        phase = "all_custom";
        session.qml_editPublicFields(mine[2]);
        session.qml_applyPrintSettingOnExit(local[0]);
        countChanges = 0;
        take();
        verify(session.eraseCustomPrintSettings([mine[2].id, mine[3].id, mine[2].id, official.id, local[0].id]).length === 0,
            "native_all_custom_erased");
        verify(countChanges === 1 && session.customPrintSettingCountInTab === 0
            && catalog.profiles(folderTab).length === 4 && session.selectedPrintSetting === null
            && String(session.printSettingToApplyOnExit.id) === String(local[0].id)
            && session.isEditingPublicFields && take() === "selectedPrintSettingChanged",
            "all_custom_coalesces_change_and_preserves_foreign_pending");
        phase = "partial_failure";
        session.qml_selectSourceTab(folderTab);
        session.qml_editPublicFields(local[2]);
        session.qml_applyPrintSettingOnExit(local[2]);
        take();
        removeAfterDelete = true;
        const errors = session.eraseCustomPrintSettings([local[0].id, local[1].id, local[2].id]);
        verify(callbackFailure === "" && !removeAfterDelete && errors.length === 2 && errors.every(message => message.length > 0),
            "subset_continues_after_native_failures");
        verify(session.selectedPrintSetting === null && session.isEditingPublicFields
            && session.printSettingToApplyOnExit.source === 0 && session.selectedSourceTab.qml_equals(folderTab)
            && take() === "printSettingToApplyOnExitChanged,selectedPrintSettingChanged",
            "partial_failure_commits_replacement_and_clears_selection");
        verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_restored");
        const remaining = catalog.profiles(folderTab);
        verify(remaining.length === 3, "partial_failure_preserves_undeleted_files");
        phase = "all_directory";
        session.qml_editPublicFields(remaining[0]);
        session.qml_applyPrintSettingOnExit(remaining[0]);
        countChanges = 0;
        take();
        verify(session.eraseCustomPrintSettings(remaining.map(profile => profile.id)).length === 0,
            "native_all_directory_erased");
        verify(countChanges === 1 && catalog.profiles(folderTab).length === 0 && listModel.printSettings.length === 0
            && session.printSettingToApplyOnExit.source === 0 && session.isEditingPublicFields
            && session.selectedPrintSetting === null && take() === "printSettingToApplyOnExitChanged,selectedPrintSettingChanged",
            "all_directory_scope_replacement_and_state");
        phase = "readonly_source";
        session.qml_selectSourceTab(session.sourceTabs[1]);
        session.qml_editPublicFields(official);
        take();
        verify(session.eraseCustomPrintSettings([official.id]).length === 0 && session.selectedPrintSetting === official
            && session.isEditingPublicFields && take() === "", "material_source_never_bulk_erased");
    }
    function startReadonlyFailure() {
        phase = "all_failure_setup";
        const official = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
            versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
        session.printSettingsApi = Settings.API;
        session.qml_selectSourceTab(folderTab);
        for (let i = 0; i < 2; ++i) verify(session.savePrintSetting(copy(official, "Read-only bulk " + i)) === "",
            "readonly_fixture_saved");
        const profiles = catalog.profiles(folderTab);
        failureIds = profiles.map(profile => profile.id);
        failurePendingId = String(profiles[0].id);
        failureProfile = profiles[0];
        session.qml_editPublicFields(profiles[0]);
        session.qml_applyPrintSettingOnExit(profiles[0]);
        verify(catalog.exportProfile(argument("--barrier"), official) === "", "readonly_fixture_barrier");
        take();
        permissionReady.start();
    }
    function finish() {
        verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
            "bulk_erasure_preserves_active_project");
        Qt.exit(0);
    }
    readonly property Timer permissionReady: Timer {
        interval: 20
        repeat: true
        onTriggered: {
            try {
                const request = new XMLHttpRequest();
                request.open("GET", argument("--ready"), false);
                request.send();
                if (request.responseText !== "ready") return;
                stop();
                phase = "all_native_failure";
                verify(session.erasePrintSetting(failureProfile) !== "" && session.selectedPrintSetting === failureProfile
                    && String(session.printSettingToApplyOnExit.id) === failurePendingId && take() === "",
                    "readonly_single_erasure_preserves_selection_and_pending");
                const errors = session.eraseCustomPrintSettings(failureIds);
                verify(errors.length === 1 && errors[0].length > 0, "all_native_filesystem_error_reported");
                verify(session.selectedPrintSetting === null && session.isEditingPublicFields
                    && String(session.printSettingToApplyOnExit.id) === failurePendingId
                    && take() === "selectedPrintSettingChanged",
                    "all_failure_clears_selection_but_retains_pending");
                finish();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
    onTriggered: {
        try {
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedAlgorithmProfileChanged",
                "selectedSourceTabChanged", "printSettingToApplyOnExitChanged"]) watch(name);
            session.customPrintSettingCountInTabChanged.connect(() => {
                ++countChanges;
                if (removeAfterDelete) {
                    removeAfterDelete = false;
                    if (catalog.removeDirectory(folderTab) !== "") callbackFailure = "native_directory_removal_failed";
                }
            });
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            if (argument("--mode") === "erase") {
                run();
                startReadonlyFailure();
                return;
            } else if (argument("--mode") === "cleanup") {
                session.printSettingsRegistry = Settings.Registry;
                session.qml_selectSourceTab(catalog.sourceTabs[2]);
                const profiles = catalog.profiles(catalog.sourceTabs[2]);
                verify(profiles.length > 0 && session.eraseCustomPrintSettings(profiles.map(profile => profile.id)).length === 0,
                    "restored_permissions_allow_native_all_erasure");
            }
            else if (argument("--mode") === "verify") verify(catalog.sourceTabs.length === 3
                && catalog.profiles(catalog.sourceTabs[0]).length === 0 && catalog.profiles(catalog.sourceTabs[2]).length === 0,
                "bulk_erasure_survives_sdk_restart");
            else throw "unknown_mode";
            finish();
        } catch (error) { fail(error); }
    }
}
