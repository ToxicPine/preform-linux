import QtQml
import Common.Native 1.0 as CommonNative
import PrintSettings 1.0 as Settings
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    property QtObject session
    property QtObject catalog
    property QtObject profile
    property QtObject snapshot
    property QtObject knobsSource
    property QtObject copiedKnobs
    property QtObject custom
    property QtObject task
    property int customChanges: 0
    property var events: []
    property string phase: "initial"
    property string active
    readonly property Component sessionComponent: Component { Native.PrintSettingsEditorSession {} }
    readonly property Component catalogComponent: Component { Native.PrintSettingsCatalog {} }
    readonly property CommonNative.StringResult message: CommonNative.StringResult {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_session", phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, events,
            suppliedUUID: knobsSource ? knobsSource.material_Scene.identifier_persistentPrintSettingUUID : null,
            profileUUID: profile ? String(profile.id) : null,
            reducedUUID: profile ? profile.qml_reduceToKnobs().material_Scene.identifier_persistentPrintSettingUUID : null}));
        Qt.exit(1);
    }
    function take() { const result = events.join(","); events = []; return result; }
    function watch(name) { session[name].connect(() => events.push(name)); }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && message.data === "", "native_custom_profile_saved");
            verify(customChanges > 0 && session.customPrintSettingCountInTab === 1, "custom_count_updates_from_registry");
            session.qml_selectSourceTab(session.sourceTabs[1]);
            verify(session.customPrintSettingCountInTab === 0, "formlabs_tab_excludes_custom_profiles");
            session.qml_selectSourceTab(session.sourceTabs[0]);
            verify(session.customPrintSettingCountInTab === 1, "custom_tab_reads_native_profiles");
            phase = "custom_knobs";
            knobsSource = custom.qml_reduceToKnobs();
            session.knobs = knobsSource;
            const pending = session.printSettingToApplyOnExit;
            verify(pending && String(pending.id) === String(custom.id), "incoming_custom_uuid_resolves_registered_profile");
            take();
            copiedKnobs = session.knobs;
            session.knobs = custom.qml_reduceToKnobs();
            verify(session.knobs === copiedKnobs && take() === "", "independent_equivalent_provider_silent");
            const unsaved = custom.qml_copyAndMakeCustom();
            session.knobs = unsaved.qml_reduceToKnobs();
            verify(session.printSettingToApplyOnExit === null
                && take() === "printSettingToApplyOnExitChanged,knobsChanged", "unknown_uuid_does_not_substitute_project_profile");
            session.knobs = knobsSource;
            verify(String(session.printSettingToApplyOnExit.id) === String(custom.id)
                && take() === "printSettingToApplyOnExitChanged,knobsChanged", "knobs_resolve_pending_before_notification");
            copiedKnobs = session.knobs;
            session.knobs = null;
            verify(session.knobs === null && copiedKnobs === null
                && String(session.printSettingToApplyOnExit.id) === String(custom.id) && take() === "knobsChanged",
                "provider_reset_keeps_pending_value");
            session.printSettingsRegistry = null;
            session.qml_applyPrintSettingOnExit(null);
            session.knobs = null;
            take();
            session.knobs = knobsSource;
            verify(session.printSettingToApplyOnExit === null && take() === "knobsChanged",
                "unconfigured_registry_does_not_substitute_project");
            session.printSettingsRegistry = Settings.Registry;
            verify(String(session.printSettingToApplyOnExit.id) === String(pending.id)
                && take() === "printSettingToApplyOnExitChanged,printSettingsRegistryChanged",
                "registry_late_binding_resolves_captured_knobs");
            session.qml_selectSourceTab("foreign");
            verify(session.selectedSourceTab.title === "" && session.selectedSourceTab.source === 0
                && session.customPrintSettingCountInTab === 0, "foreign_source_normalizes_to_default_value");
            take();
            session.qml_selectSourceTab(42);
            verify(take() === "", "equivalent_default_source_silent");
            session.qml_selectSourceTab(session.sourceTabs[0]);
            phase = "weak_lifetime";
            session.qml_editPublicFields(profile);
            take();
            catalog.destroy();
            afterCatalog.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            session = sessionComponent.createObject(check);
            verify(session && session.isSelecting && !session.isEditing, "initial_selecting_state");
            verify(session.selectedPrintSetting === null, "initial_selected_profile_null");
            verify(session.selectedAlgorithmProfile === null, "initial_selected_algorithm_null");
            verify(session.printSettingToApplyOnExit === null, "initial_pending_null");
            verify(session.printSettingsApi === null, "initial_api_null");
            verify(session.printSettingsRegistry === null, "initial_registry_null");
            verify(session.knobs === null, "initial_knobs_null");
            verify(!session.isEditingPrintSetting && !session.isEditingPublicFields && !session.isEditingPrivateFields
                && !session.isEditingAlgorithmProfile && !session.isEditingAlgorithmProfilePublicFields
                && !session.isEditingAlgorithmProfilePrivateFields, "initial_edit_flags");
            verify(session.sourceTabs.length === 2 && session.sourceTabs[0].title === "My Settings"
                && session.sourceTabs[1].title === "Formlabs Settings"
                && session.selectedSourceTab.qml_equals(session.sourceTabs[0])
                && session.customPrintSettingCountInTab === 0, "initial_builtin_sources");
            for (const name of ["stateChanged", "selectedPrintSettingChanged", "selectedAlgorithmProfileChanged",
                "selectedSourceTabChanged", "printSettingToApplyOnExitChanged", "knobsChanged",
                "printSettingsApiChanged", "printSettingsRegistryChanged"]) watch(name);
            session.qml_editPublicFields(null);
            session.qml_cancelEditing();
            session.qml_applyPrintSettingOnExit(null);
            verify(take() === "", "empty_operations_silent");
            session.printSettingsApi = Settings.API;
            session.printSettingsApi = Settings.API;
            verify(session.printSettingsApi === Settings.API && take() === "printSettingsApiChanged",
                "api_borrow_identity");
            session.printSettingsRegistry = Settings.Registry;
            session.printSettingsRegistry = Settings.Registry;
            verify(session.printSettingsRegistry === Settings.Registry && take() === "printSettingsRegistryChanged",
                "registry_borrow_identity");
            session.qml_selectSourceTab(session.sourceTabs[1]);
            session.qml_selectSourceTab(session.sourceTabs[1]);
            verify(take() === "selectedSourceTabChanged", "source_value_equality");
            catalog = catalogComponent.createObject(check, {registry: Settings.Registry});
            profile = catalog.profiles(session.sourceTabs[1])[0];
            verify(profile && profile.source === 0, "genuine_native_profile");
            take();
            phase = "editing";
            session.qml_editPublicFields(profile);
            verify(session.selectedPrintSetting === profile && session.isEditing && !session.isSelecting
                && session.isEditingPrintSetting && session.isEditingPublicFields
                && !session.isEditingPrivateFields && !session.isEditingAlgorithmProfile,
                "public_edit_borrows_profile");
            verify(take() === "selectedPrintSettingChanged,stateChanged", "edit_signal_order");
            session.qml_editPublicFields(profile);
            verify(take() === "", "repeated_edit_silent");
            const alternative = catalog.profiles(session.sourceTabs[1])[1];
            session.qml_editPublicFields(alternative);
            verify(session.selectedPrintSetting === alternative && session.isEditingPublicFields
                && take() === "selectedPrintSettingChanged", "switch_edit_selection_preserves_state");
            session.qml_editPublicFields(profile);
            verify(take() === "selectedPrintSettingChanged", "restore_edit_selection");
            profile.name = "Unsaved editor λ";
            session.qml_selectSourceTab(session.sourceTabs[0]);
            verify(session.selectedPrintSetting === profile && session.isEditing, "source_change_keeps_edit");
            take();
            session.qml_cancelEditing();
            verify(take() === "stateChanged,selectedPrintSettingChanged" && session.isSelecting
                && session.selectedPrintSetting === null && profile.name === "Unsaved editor λ",
                "cancel_order_and_borrowed_wrapper_preserved");
            phase = "snapshot";
            session.qml_applyPrintSettingOnExit(profile);
            snapshot = session.printSettingToApplyOnExit;
            const second = session.printSettingToApplyOnExit;
            verify(snapshot && snapshot !== profile && second !== snapshot && snapshot.qml_equalTo(profile)
                && second.qml_equalTo(snapshot), "pending_getter_publishes_fresh_snapshots");
            verify(take() === "printSettingToApplyOnExitChanged", "snapshot_changed_once");
            session.qml_applyPrintSettingOnExit(profile);
            verify(take() === "", "equal_native_value_silent");
            snapshot.name = "Published snapshot λ";
            profile.name = "Further unsaved change";
            verify(session.printSettingToApplyOnExit.name === "Unsaved editor λ", "snapshot_value_isolated");
            session.qml_applyPrintSettingOnExit(profile);
            verify(session.printSettingToApplyOnExit.name === "Further unsaved change"
                && take() === "printSettingToApplyOnExitChanged", "same_uuid_changed_value_replaces_snapshot");
            session.qml_applyPrintSettingOnExit(null);
            verify(session.printSettingToApplyOnExit === null && snapshot.name === "Published snapshot λ"
                && take() === "printSettingToApplyOnExitChanged", "clearing_keeps_published_snapshot_alive");
            phase = "knobs";
            knobsSource = Native.ProjectInfo.activeKnobs;
            session.knobs = knobsSource;
            copiedKnobs = session.knobs;
            verify(copiedKnobs && copiedKnobs !== knobsSource
                && JSON.stringify(copiedKnobs.getKeyValuePairs()) === JSON.stringify(knobsSource.getKeyValuePairs()),
                "material_provider_owned_native_copy");
            const pending = session.printSettingToApplyOnExit;
            verify(pending === null && knobsSource.material_Scene.identifier_persistentPrintSettingUUID
                === "{00000000-0000-0000-0000-000000000000}", "null_uuid_does_not_substitute_project_profile");
            verify(take() === "knobsChanged", "null_uuid_knobs_notification");
            session.knobs = knobsSource;
            verify(session.knobs === copiedKnobs && take() === "", "equivalent_provider_silent");
            session.knobs = null;
            verify(session.knobs === null && copiedKnobs === null && take() === "knobsChanged",
                "provider_reset_preserves_pending_and_releases_copy");
            phase = "custom_count";
            session.customPrintSettingCountInTabChanged.connect(() => ++customChanges);
            custom = profile.qml_copyAndMakeCustom();
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, message);
            verify(task, "native_store_task_created");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer afterCatalog: Timer {
        interval: 30
        onTriggered: {
            try {
                verify(catalog === null && profile === null && session.selectedPrintSetting === null
                    && session.isEditingPublicFields && take() === "", "weak_invalidation_silent_keeps_state");
                session.qml_cancelEditing();
                verify(take() === "stateChanged", "cancel_dead_selection");
                session.destroy();
                afterSession.start();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer afterSession: Timer {
        interval: 30
        onTriggered: {
            try {
                verify(session === null && snapshot && snapshot.name === "Published snapshot λ",
                    "published_snapshot_outlives_session");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                    "editor_preserves_active_project");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
