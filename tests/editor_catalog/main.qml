import QtQml
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Component catalogComponent: Component { Native.PrintSettingsCatalog {} }
    readonly property CommonNative.StringResult message: CommonNative.StringResult {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property var catalog
    property var task
    property var custom
    property QtObject retired
    property var oldTabs
    property string active
    property string phase: "initial"
    property int profileChanges: 0
    property int sourceChanges: 0
    function verify(condition, code) { if (!condition) throw code; }
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "editor_catalog",
            code: typeof error === "string" ? error : "qml_exception", phase,
            profileChanges, sourceChanges, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && message.data === "", "native_profile_stored");
            verify(profileChanges > 0, "native_registry_invalidates_cache");
            const profiles = catalog.profiles(catalog.sourceTabs[0]);
            verify(profiles.length === 1 && profiles[0].source === 1
                && String(profiles[0].id) === String(custom.id)
                && profiles[0].name === "Editor catalog λ", "custom_source_contains_native_profile");
            verify(catalog.profiles(oldTabs[0])[0] === profiles[0], "equivalent_source_reuses_cached_wrapper");
            verify(retired && retired.source === 0, "published_snapshot_survives_invalidation");
            custom.name = "Local unsaved change";
            verify(profiles[0].name === "Editor catalog λ", "catalog_snapshot_is_independent");
            phase = "directory_sources";
            verify(catalog.addDirectory(argument("--missing-directory")) !== "" && catalog.sourceTabs.length === 2,
                "native_add_directory_error");
            verify(catalog.addDirectory(argument("--source-directory")) === "", "native_directory_added");
            const folder = catalog.sourceTabs[2];
            verify(catalog.sourceTabs.length === 3 && folder.isConfigurableSourceDir && folder.source === 1
                && folder.title === "library λ" && folder.loggingName === "Configurable Source Dir",
                "native_directory_source_value");
            verify(decodeURI(String(catalog.directoryURL(folder))) === decodeURI(argument("--source-directory")),
                "native_directory_url");
            verify(catalog.profiles(folder).length === 0, "native_empty_directory_snapshot");
            catalog.addDirectory(argument("--source-directory"));
            verify(catalog.sourceTabs.length === 3 && folder.qml_equals(catalog.sourceTabs[2]),
                "duplicate_source_does_not_duplicate_tabs");
            const exported = resolver.cloneProfile(custom);
            verify(exported && resolver.error === "", "native_export_snapshot");
            exported.name = "Folder snapshot λ";
            verify(catalog.exportProfile(argument("--missing-file"), exported) !== "",
                "native_export_error");
            verify(catalog.exportProfile(argument("--source-file"), exported) === "", "native_fps_export");
            verify(catalog.syncDirectory(folder) === "", "native_directory_refresh");
            verify(catalog.profiles(folder).length === 0, "native_directory_excludes_existing_uuid");
            const unique = exported.qml_copyAndMakeCustom();
            unique.name = "Folder snapshot λ";
            verify(catalog.exportProfile(argument("--source-file"), unique) === "", "native_unique_fps_export");
            verify(catalog.syncDirectory(folder) === "", "native_unique_directory_refresh");
            const files = catalog.profiles(folder);
            verify(files.length === 1 && files[0].name === "Folder snapshot λ"
                && String(files[0].id) === String(unique.id), "native_directory_profile_value");
            verify(catalog.profiles(catalog.sourceTabs[0])[0].name === "Editor catalog λ",
                "directory_export_preserves_library_source");
            verify(catalog.removeDirectory(folder) === "" && catalog.sourceTabs.length === 2,
                "native_directory_removed");
            verify(folder.title === "library λ" && decodeURI(String(catalog.directoryURL(folder))) === decodeURI(argument("--source-directory")),
                "removed_source_value_remains_valid");
            verify(catalog.syncDirectory(folder) !== "", "native_removed_directory_error");
            verify(catalog.profiles(folder).length === 0, "removed_directory_clears_stale_profiles");
            verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                "catalog_preserves_project");
            catalog.registry = null;
            verify(catalog.sourceTabs.length === 0 && retired && retired.source === 0,
                "unconfigured_catalog_keeps_published_snapshots");
            catalog.registry = Settings.Registry;
            verify(catalog.sourceTabs.length === 2 && catalog.profiles(catalog.sourceTabs[0]).length === 1,
                "registry_rebind_reads_native_store");
            phase = "lifetime";
            catalog.destroy();
            released.start();
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            catalog = catalogComponent.createObject(check);
            verify(catalog && catalog.sourceTabs.length === 0 && catalog.registry === null,
                "unconfigured_catalog");
            catalog.registry = Settings.Registry;
            oldTabs = catalog.sourceTabs;
            verify(oldTabs.length === 2 && oldTabs[0].title === "My Settings" && oldTabs[0].source === 1
                && oldTabs[1].title === "Formlabs Settings" && oldTabs[1].source === 0,
                "original_source_order_and_values");
            catalog.profilesChanged.connect(() => ++profileChanges);
            catalog.sourceTabsChanged.connect(() => ++sourceChanges);
            verify(catalog.profiles(oldTabs[0]).length === 0, "isolated_custom_source_empty");
            const profiles = catalog.profiles(oldTabs[1]);
            verify(profiles.length > 0 && profiles.every(value => value && value.source === 0),
                "native_formlabs_source");
            verify(profiles[0] === catalog.profiles(catalog.sourceTabs[1])[0], "stable_wrappers_between_reads");
            retired = profiles[0];
            verify(retired.qml_equalTo(Settings.Registry.qml_findPrintSetting(retired.id)),
                "native_profile_matches_registry_value");
            custom = retired.qml_copyAndMakeCustom();
            custom.name = "Editor catalog λ";
            phase = "native_store";
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, message);
            verify(task, "native_store_task_created");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer released: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(catalog === null && retired === null, "catalog_releases_native_snapshots");
                verify(oldTabs[0].title === "My Settings" && oldTabs[0].qml_equals(oldTabs[0]),
                    "source_values_survive_catalog");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
