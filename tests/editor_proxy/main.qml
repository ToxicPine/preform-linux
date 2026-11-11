import QtQuick
import QtQuick.Window
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor
import LibPreForm.Native 1.0 as Native
import NativeEditorProxyFixture 1.0 as Fixtures

Window {
    id: check
    width: 320
    height: 240
    visible: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {
        printSettingsApi: Settings.API
        printSettingsRegistry: Settings.Registry
    }
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Editor.PrintSettingsListModel source: Editor.PrintSettingsListModel { registry: Settings.Registry }
    readonly property Fixtures.ProxyFixture fixture: Fixtures.ProxyFixture {}
    readonly property QtObject foreign: QtObject {}
    readonly property Component temporarySource: Component { Fixtures.ProxyFixture {} }
    readonly property Editor.PrintSettingsSortFilterProxyModel proxy: Editor.PrintSettingsSortFilterProxyModel {}
    property var retiredSource
    property var profiles
    property var active
    property string phase: "initial"
    property int modelChanges: 0
    property int pluginChanges: 0
    property int searchChanges: 0
    property int layouts: 0
    property int resets: 0
    ListView {
        id: view
        anchors.fill: parent
        model: check.phase === "delegates" ? check.proxy : null
        delegate: Item {
            required property Settings.PrintSetting printSetting
            width: 200
            height: 30
            Text { text: parent.printSetting.name }
        }
    }
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function path(name) { return argument("--test-root") + name; }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_proxy",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            modelChanges, pluginChanges, searchChanges, layouts, resets}));
        Qt.exit(1);
    }
    function row(index) { return proxy.data(proxy.index(index, 0), 257); }
    function names() { return Array.from({length:proxy.rowCount()}, (_, index) => row(index).name); }
    function expectNames(expected, code) { verify(JSON.stringify(names()) === JSON.stringify(expected), code); }
    function named(name) { return profiles.find(profile => profile.name === name); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const official = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            verify(official && resolver.error === "", "native_official_profile");
            if (argument("--mode") === "seed") {
                const custom = official.qml_copyAndMakeCustom();
                custom.name = "Älpha λ [literal]";
                custom.description = "Detailed resin Δ";
                verify(session.exportPrintSetting(path("seed.fps"), custom) === "", "native_seed_export");
                Qt.exit(0); return;
            }
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            verify(fixture.saveContract(proxy, path("contract.json")), "proxy_metadata_recorded");
            phase = "defaults";
            verify(proxy.model === null && proxy.pluginManager === null && proxy.printerTypeFilter === ""
                && proxy.materialNameFilter === "" && proxy.searchFilter === "" && proxy.rowCount() === 0,
                "original_proxy_defaults");
            verify(proxy.qml_rowOf(null) === -1 && proxy.qml_shownCustomPrintSettingIds().length === 0,
                "empty_identity_queries");
            proxy.modelChanged.connect(() => ++modelChanges);
            proxy.pluginManagerChanged.connect(() => ++pluginChanges);
            proxy.searchFilterChanged.connect(() => ++searchChanges);
            proxy.layoutChanged.connect(() => ++layouts);
            proxy.modelReset.connect(() => ++resets);
            fixture.rows = [official];
            proxy.model = fixture;
            verify(proxy.model === fixture && modelChanges === 1 && proxy.rowCount() === 0,
                "source_assignment_without_plugin_hides_rows");
            proxy.model = fixture;
            verify(modelChanges === 1, "equal_source_is_silent");
            proxy.pluginManager = Plugins.Manager;
            verify(proxy.rowCount() === 0 && pluginChanges === 1, "empty_filters_are_literal");
            proxy.printerTypeFilter = "All Printer Types";
            proxy.materialNameFilter = "All Materials";
            verify(proxy.rowCount() === 1 && row(0) === official, "available_canonical_builtin_shown");
            proxy.pluginManager = Plugins.Manager;
            verify(pluginChanges === 1, "equal_plugin_is_silent");
            proxy.pluginManager = null;
            verify(pluginChanges === 2 && proxy.rowCount() === 0, "clearing_plugin_removes_rows");
            proxy.pluginManager = Plugins.Manager;
            verify(pluginChanges === 3 && proxy.rowCount() === 1, "restoring_plugin_rebuilds_rows");
            phase = "identity";
            const equivalent = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            verify(equivalent !== official && proxy.qml_rowOf(equivalent) === 0,
                "builtin_lookup_uses_native_material_identity");
            const different = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPGR05",layer_thickness_mm:0.1});
            verify(different && proxy.qml_rowOf(different) === -1, "different_builtin_identity_is_absent");
            const custom = official.qml_copyAndMakeCustom();
            verify(proxy.qml_rowOf(custom) === -1 && proxy.qml_shownCustomPrintSettingIds().length === 0,
                "custom_uuid_does_not_match_builtin_identity");
            custom.name = "Älpha λ [literal]";
            custom.description = "Detailed resin Δ";
            fixture.rows = [null, "foreign", foreign, custom];
            verify(proxy.rowCount() === 1 && row(0) === custom, "invalid_roles_are_ignored");
            phase = "search";
            for (const text of ["ÄLPHA", "Λ", "[literal]", "RESIN Δ", custom.materialNameWithVersion.toUpperCase(), custom.layerThicknessAsString, "Form 4"]) {
                proxy.searchFilter = text;
                verify(proxy.rowCount() === 1, "literal_unicode_search_matches_native_presentation");
            }
            proxy.searchFilter = ".*";
            verify(proxy.rowCount() === 0 && proxy.qml_rowOf(custom) === -1,
                "search_is_not_regex_and_lookup_is_limited_to_visible_rows");
            const changed = searchChanges;
            proxy.searchFilter = ".*";
            verify(searchChanges === changed, "equal_search_is_silent");
            proxy.searchFilter = " Älpha";
            verify(proxy.rowCount() === 0, "search_preserves_whitespace");
            proxy.searchFilter = "";
            proxy.printerTypeFilter = "Form 4";
            proxy.materialNameFilter = custom.materialName;
            verify(proxy.rowCount() === 1, "exact_printer_and_material_filters");
            proxy.materialNameFilter = custom.materialName.toLowerCase();
            verify(proxy.rowCount() === 0, "material_filter_is_case_sensitive");
            proxy.printerTypeFilter = "All Printer Types";
            proxy.materialNameFilter = "All Materials";
            phase = "native_dates";
            verify(session.qml_addConfigurableSourceDir(path("library")) === "", "native_fps_directory_loaded");
            const folder = session.sourceTabs[2];
            profiles = catalog.profiles(folder);
            verify(profiles.length === 6, "all_native_date_fixtures_loaded");
            fixture.rows = [named("tie B"), named("tie A"), named("undated Z"), named("older"), named("newer"), named("undated A")];
            expectNames(["tie B","tie A","newer","older","undated A","undated Z"],
                "newest_first_equal_dates_stable_and_undated_names_sorted");
            const ids = Array.from(proxy.qml_shownCustomPrintSettingIds(), String);
            verify(JSON.stringify(ids) === JSON.stringify(Array.from({length:6}, (_, index) => String(row(index).id))),
                "typed_custom_ids_follow_visible_proxy_order");
            phase = "source_reset";
            source.selectedSourceTab = folder;
            verify(fixture.profileSequence(source), "original_typed_profile_sequence_and_copy_on_write");
            proxy.model = source;
            verify(proxy.rowCount() === 6 && modelChanges === 2 && resets > 0,
                "original_list_model_drives_proxy");
            const snapshot = named("newer");
            verify(proxy.qml_rowOf(snapshot) >= 0 && row(proxy.qml_rowOf(snapshot)) !== snapshot,
                "custom_lookup_uses_uuid_across_native_snapshots");
            proxy.searchFilter = "newer";
            verify(proxy.rowCount() === 1 && String(proxy.qml_shownCustomPrintSettingIds()[0]) === String(snapshot.id),
                "visible_custom_ids_follow_filter_changes");
            proxy.searchFilter = "";
            phase = "delegates";
            view.forceLayout();
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 100
        onTriggered: {
            try {
                verify(view.count === 6 && view.itemAtIndex(0) && view.itemAtIndex(0).printSetting === row(0),
                    "qt_delegates_read_original_typed_role");
                proxy.model = 42;
                verify(proxy.model === null && proxy.rowCount() === 0, "invalid_source_converts_to_null");
                proxy.model = foreign;
                verify(proxy.model === null, "non_model_object_converts_to_null");
                retiredSource = temporarySource.createObject(check, {rows:[profiles[0]]});
                proxy.model = retiredSource;
                verify(proxy.rowCount() === 1, "temporary_source_is_live");
                phase = "lifetime";
                retiredSource.destroy();
                released.start();
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer released: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(retiredSource === null && proxy.model === null && proxy.rowCount() === 0,
                    "qt_source_destruction_clears_mapping");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                    "editor_proxy_preserves_project");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 180000; running: true; onTriggered: check.fail("timeout") }
}
