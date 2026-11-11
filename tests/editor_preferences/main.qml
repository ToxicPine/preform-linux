import QtQuick
import QtQuick.Window
import PrintSettings.Editor 1.0 as Editor
import LibPreForm.Native 1.0 as Native
import NativeEditorPreferencesFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 800
    readonly property Fixtures.PreferencesFixture fixture: Fixtures.PreferencesFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property var events: fixture.events
    readonly property var boundTags: Editor.PreferencesRegistry.tags
    property string phase: "initial"
    property var profile
    property var grid
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function verify(condition, code) { if (!condition) throw code; }
    function equal(a,b) { return JSON.stringify(a) === JSON.stringify(b); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_preferences",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,events}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const preferences = Editor.PreferencesRegistry;
            const mode = argument("--mode");
            if (mode === "grid") {
                phase = "original_grid";
                const stock = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
                verify(stock && resolver.error === "", "native_profile_resolved");
                profile = stock.qml_copyAndMakeCustom();
                const component = Qt.createComponent("qrc:/qt/qml/PrintSettings/Fields/FieldsView.qml");
                verify(component.status === Component.Ready, "original_grid_component_ready");
                grid = component.createObject(check.contentItem, {
                    width:check.width,height:check.height,printSetting:profile,
                    defaultKnobs:profile.baseMaterial,disableEditor:false,fields:profile.publicFields
                });
                verify(grid && grid.fields.length === profile.publicFields.length,
                    "original_grid_has_native_fields");
                visible = true;
                finish.start();
                return;
            }
            if (mode === "restart") {
                phase = "restart";
                verify(equal(preferences.tags,["λ"]) && equal(preferences.expandedCategories,["A","C"]),
                    "tag_and_category_preferences_survive_process_restart");
                verify(preferences.getNameColumnWidth() === 120.5 && preferences.getDescriptionColumnWidth() === 220
                    && preferences.getValueColumnWidth() === 140 && preferences.getTotalWidth() === 500,
                    "column_widths_survive_process_restart");
                Qt.exit(0);
                return;
            }
            verify(fixture.save(preferences, argument("--test-root") + "contract.json"), "original_contract_saved");
            verify(equal(preferences.tags,[]) && equal(preferences.expandedCategories,[])
                && preferences.getNameColumnWidth() === 0 && preferences.getDescriptionColumnWidth() === 0
                && preferences.getValueColumnWidth() === 0 && preferences.getTotalWidth() === 0,
                "original_empty_defaults");
            verify(fixture.observe(preferences), "private_native_notifications_connected");
            phase = "tags";
            preferences.tags = ["z","a","a","λ","A","😀","\ue000"];
            verify(equal(boundTags,["A","a","z","λ","😀","\ue000"])
                && equal(events,["tagsChanged"]), "tags_are_unique_and_qt_case_sensitive_sorted");
            fixture.clearEvents();
            preferences.tags = ["λ","a","A","a","z","\ue000","😀"];
            verify(events.length === 0, "equivalent_tag_sets_are_silent");
            verify(fixture.setTags(preferences,["b","b","a"]) && equal(fixture.getTags(preferences),["a","b"]),
                "actual_cpp_tag_set_invokable_roundtrip");
            verify(!preferences.isTagChecked("A") && preferences.isTagChecked("a"), "tags_use_case_sensitive_membership");
            preferences.toggleTag("λ");
            preferences.toggleTag("a");
            preferences.filterTags(["λ","unused"]);
            verify(equal(preferences.tags,["λ"]), "toggle_and_filter_preserve_native_set_semantics");
            fixture.clearEvents();
            preferences.filterTags(["λ"]);
            verify(events.length === 0, "unchanged_tag_filter_is_silent");
            phase = "categories";
            preferences.expandedCategories = ["B","A","B"];
            verify(equal(preferences.getExpandedCategories(),["B","A","B"])
                && equal(events,["expandedCategoriesChanged"]), "categories_preserve_order_and_duplicates");
            fixture.clearEvents();
            preferences.setExpandedCategories(["B","A","B"]);
            verify(events.length === 0, "equivalent_category_list_is_silent");
            preferences.toggleCategory("B");
            preferences.toggleCategory("C");
            verify(equal(preferences.expandedCategories,["A","C"]), "category_toggle_removes_all_matches_or_appends");
            phase = "widths";
            fixture.clearEvents();
            preferences.setNameColumnWidth(120.5);
            preferences.setNameColumnWidth(120.5);
            preferences.setNameColumnWidth(120.5 + 1e-13);
            preferences.setDescriptionColumnWidth(220);
            preferences.setValueColumnWidth(140);
            preferences.setTotalWidth(500);
            verify(events.length === 4 && events.every(name => name === "columnWidthsChanged")
                && preferences.getNameColumnWidth() === 120.5, "widths_use_original_qt_fuzzy_equality");
            const stored = fixture.stored();
            verify(equal(stored.tags,["λ"]) && equal(stored.expandedCategories,["A","C"])
                && stored.nameColumnWidth === 120.5 && stored.descriptionColumnWidth === 220
                && stored.valueColumnWidth === 140 && stored.totalWidth === 500,
                "values_use_original_qsettings_group_and_keys");
            Qt.exit(0);
        } catch(error) { fail(error); }
    });
    Timer {
        id: finish
        interval: 500
        onTriggered: {
            try {
                verify(grid.nameColumnWidth > 0 && grid.descriptionColumnWidth > 0 && grid.valueColumnWidth > 0,
                    "original_grid_restores_and_lays_out_columns");
                grid.pressUndo();
                grid.releaseUndoRedo();
                grid.pressRedo();
                grid.releaseUndoRedo();
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
