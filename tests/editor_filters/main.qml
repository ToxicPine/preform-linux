import QtQuick
import QtQuick.Window
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor
import LibPreForm.Native 1.0 as Native
import NativeEditorFiltersFixture 1.0 as Fixtures

Window {
    id: check
    width: 750
    height: 300
    visible: true
    readonly property Editor.PrintSettingsComboBoxModels choices: Editor.PrintSettingsComboBoxModels {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Fixtures.FilterFixture fixture: Fixtures.FilterFixture {}
    property QtObject header
    property var retiring
    property var active
    property var originals
    property var events: []
    property string phase: "initial"
    property string printerName
    property string secondPrinterName
    property string materialName
    property int releases: 0
    property int actions: 0
    property string requestedMachine
    property string requestedMaterial
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function path(name) { return argument("--test-root") + name; }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_filters",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            events:events.slice(-20),printers:choices.printSettingsPrinterTypeSet.length,
            materials:choices.printSettingsMaterialNamesSet.length,requestedMachine,requestedMaterial}));
        Qt.exit(1);
    }
    function stock(machine, code) {
        requestedMachine = machine;
        requestedMaterial = code;
        const profile = resolver.resolve({machine_type_id:machine,required_capabilities:[],versioned_material_code:code,layer_thickness_mm:0.1});
        verify(profile && resolver.error === "", "native_stock_profile_resolved");
        return profile;
    }
    function product(profile) { return Plugins.Manager.qml_getProductName(Plugins.Manager.qml_createMachineTypeModel(profile.machineTypeIdAndCapabilities)); }
    function resetEvents() { events = []; }
    function expectEvents(expected, code) { verify(JSON.stringify(events) === JSON.stringify(expected), code); }
    function validRows(rows) {
        for (const row of rows) {
            verify(JSON.stringify(Object.keys(row).sort()) === JSON.stringify(["dimmed","enabled","hasDivider","icon","secondaryText","text"]), "original_choice_row_shape");
            verify(typeof row.text === "string" && typeof row.icon === "string" && row.enabled === true,
                "original_choice_row_types_and_enabled_state");
            verify(row.dimmed === (row.secondaryText === "0"), "count_controls_dimming");
        }
    }
    function find(rows, text) { return rows.find(row => row.text === text); }
    function assertGrouped(rows, skip) {
        validRows(rows);
        let zeros = false, firstZero = -1;
        for (let index = skip; index < rows.length; ++index) {
            const zero = rows[index].secondaryText === "0";
            if (zero && firstZero < 0) firstZero = index;
            verify(!zeros || zero, "nonzero_choices_precede_zero_choices");
            if (index > skip && zero === zeros) verify(rows[index-1].text <= rows[index].text, "choice_groups_remain_case_sensitive_alphabetical");
            zeros = zero;
        }
        for (let index = skip; index < rows.length; ++index) {
            verify(rows[index].hasDivider === (index === firstZero && firstZero > skip), "one_divider_between_populated_and_empty_groups");
        }
    }
    function descendants(item, predicate) {
        let found = predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) found = found.concat(descendants(child, predicate));
        return found;
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const session = Editor.PrintSettingsFilterSession;
            verify(session.storedPrinterTypeFilter() === "" && session.storedMaterialFilter() === ""
                && !session.hasStoredFilter("{00000000-0000-0000-0000-000000000000}"),
                "filter_memory_starts_empty_each_process");
            if (argument("--mode") === "restart") { Qt.exit(0); return; }
            active = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            verify(fixture.save(choices, path("combo-contract.json")) && fixture.save(session, path("session-contract.json")), "original_contracts_recorded");
            verify(choices.pluginManager === null && choices.registry === null && choices.printSettings.length === 0
                && choices.printerTypeSelectionIndex === -1 && !choices.showItemCounts
                && choices.printSettingsPrinterTypeSet.length === 0 && choices.printSettingsMaterialNamesSet.length === 0,
                "original_combo_constructor_defaults");
            verify(choices.indexOfPrinterType("missing") === 0 && choices.indexOfMaterial("missing") === 0,
                "original_absent_choice_index_is_zero");
            for (const name of ["pluginManagerChanged","registryChanged","printSettingsChanged","printerTypeSelectionIndexChanged","printerTypeSetChanged","materialNamesSetChanged","showItemCountsChanged"])
                choices[name].connect(() => events.push(name));
            phase = "snapshots";
            const black = stock("FORM-4-0", "FLGPBK05").qml_copyAndMakeCustom();
            const grey = stock("FORM-4-0", "FLGPGR05").qml_copyAndMakeCustom();
            const large = stock("FRML-4-0", "FLGPBK05").qml_copyAndMakeCustom();
            printerName = product(black);
            secondPrinterName = product(large);
            materialName = black.materialName;
            verify(printerName !== secondPrinterName && materialName !== grey.materialName, "distinct_native_choice_values");
            originals = [black, grey, large, black];
            choices.printSettings = [null, ...originals];
            expectEvents(["printSettingsChanged"], "input_without_plugin_only_notifies_input");
            const first = choices.printSettings, second = choices.printSettings;
            verify(first.length === 4 && first[0] !== black && first[0] !== second[0]
                && first[0].qml_equalTo(black) && first[3].qml_equalTo(black), "input_drops_null_and_publishes_fresh_native_snapshots");
            const originalName = black.name;
            black.name = "Source mutation λ";
            first[0].name = "Published mutation β";
            verify(choices.printSettings[0].name === originalName && choices.printSettings[3].name === originalName,
                "stored_native_values_are_independent_of_input_and_getter_edits");
            resetEvents();
            choices.pluginManager = Plugins.Manager;
            expectEvents(["pluginManagerChanged","printerTypeSetChanged","materialNamesSetChanged"], "plugin_notification_precedes_choice_models");
            let printers = choices.printSettingsPrinterTypeSet, materials = choices.printSettingsMaterialNamesSet;
            validRows(printers); validRows(materials);
            verify(printers.length === 2 && printers[0].text < printers[1].text
                && choices.indexOfPrinterType(printerName) >= 0 && choices.indexOfPrinterType(secondPrinterName) >= 0,
                "unique_native_printer_choices_without_invented_all_row");
            verify(materials.length === 3 && materials[0].text === "All Materials"
                && materials[0].icon === "qrc:/icons/print-settings-editor/resin-droplet"
                && find(materials, materialName).icon === "qrc:/lib/UI/icons/resin_droplets/FLGPBK.svg",
                "original_material_choices_and_icon_resources");
            for (const row of [...printers,...materials]) verify(row.secondaryText === "" && !row.dimmed && !row.hasDivider, "counts_hidden_by_default");
            resetEvents();
            choices.pluginManager = Plugins.Manager;
            choices.registry = null;
            choices.showItemCounts = false;
            choices.printerTypeSelectionIndex = -1;
            expectEvents([], "equivalent_scalar_and_pointer_inputs_are_silent");
            phase = "counts";
            choices.showItemCounts = true;
            expectEvents(["showItemCountsChanged","printerTypeSetChanged","materialNamesSetChanged"], "count_flag_notifies_before_rebuild");
            printers = choices.printSettingsPrinterTypeSet;
            materials = choices.printSettingsMaterialNamesSet;
            verify(find(printers, printerName).secondaryText === "3" && find(printers, secondPrinterName).secondaryText === "1"
                && materials[0].secondaryText === "4" && find(materials, materialName).secondaryText === "3",
                "counts_include_each_input_snapshot_and_duplicate");
            resetEvents();
            choices.printerTypeSelectionIndex = choices.indexOfPrinterType(secondPrinterName);
            expectEvents(["materialNamesSetChanged","printerTypeSelectionIndexChanged"], "material_refresh_precedes_printer_selection_notification");
            materials = choices.printSettingsMaterialNamesSet;
            verify(materials.length === 2 && materials[0].secondaryText === "1" && materials[1].text === materialName,
                "material_choices_and_counts_follow_selected_printer");
            choices.printerTypeSelectionIndex = 999999;
            verify(choices.printSettingsMaterialNamesSet.length === 3 && choices.printSettingsMaterialNamesSet[0].secondaryText === "4",
                "out_of_range_selection_means_unfiltered_materials");
            choices.printerTypeSelectionIndex = -1;
            resetEvents();
            choices.printSettings = originals;
            expectEvents(["printerTypeSetChanged","materialNamesSetChanged","printSettingsChanged"], "input_assignment_always_refreshes_before_its_notification");
            phase = "registry_universe";
            choices.printSettings = [black];
            resetEvents();
            choices.registry = Settings.Registry;
            expectEvents(["registryChanged","printerTypeSetChanged","materialNamesSetChanged"], "registry_notifies_before_available_universe_refresh");
            printers = choices.printSettingsPrinterTypeSet;
            verify(printers.length > 2 && printers[0].text === printerName && printers[0].secondaryText === "1", "registry_choices_include_printers_absent_from_tab");
            assertGrouped(printers, 0);
            choices.printerTypeSelectionIndex = choices.indexOfPrinterType(printerName);
            materials = choices.printSettingsMaterialNamesSet;
            verify(materials.length > 3 && materials[0].secondaryText === "1" && find(materials, materialName).secondaryText === "1",
                "registry_material_universe_and_current_tab_counts_are_separate");
            assertGrouped(materials, 1);
            resetEvents();
            choices.registry = Settings.Registry;
            expectEvents([], "equivalent_registry_is_silent");
            choices.registry = null;
            verify(choices.printSettingsPrinterTypeSet.length === 1 && choices.printSettingsMaterialNamesSet.length === 2,
                "clearing_registry_falls_back_to_stored_input");
            const retained = JSON.stringify([choices.printSettingsPrinterTypeSet,choices.printSettingsMaterialNamesSet]);
            resetEvents();
            choices.pluginManager = null;
            expectEvents(["pluginManagerChanged"], "clearing_plugin_preserves_cached_choice_models");
            choices.printSettings = [];
            verify(JSON.stringify([choices.printSettingsPrinterTypeSet,choices.printSettingsMaterialNamesSet]) === retained,
                "unavailable_plugin_retains_original_cached_choices");
            choices.pluginManager = Plugins.Manager;
            verify(choices.printSettingsPrinterTypeSet.length === 0 && choices.printSettingsMaterialNamesSet.length === 1
                && choices.printSettingsMaterialNamesSet[0].secondaryText === "0", "restoring_plugin_rebuilds_empty_input");
            phase = "session";
            const other = grey.qml_copyAndMakeCustom();
            session.storeFilter(black.id, printerName, materialName);
            verify(session.hasStoredFilter(String(black.id).toUpperCase()) && !session.hasStoredFilter(other.id), "stored_filter_uses_native_uuid_equality");
            session.storeFilter(other.id, "Printer λ", "Material Δ");
            verify(!session.hasStoredFilter(black.id) && session.hasStoredFilter(other.id)
                && session.storedPrinterTypeFilter() === "Printer λ" && session.storedMaterialFilter() === "Material Δ",
                "only_latest_profile_filters_are_kept");
            session.storeFilter("{00000000-0000-0000-0000-000000000000}", "", "");
            verify(session.hasStoredFilter("{00000000-0000-0000-0000-000000000000}"), "null_uuid_can_be_explicitly_stored");
            retiring = grey.qml_copyAndMakeCustom();
            retiring.name = "Retained λ";
            choices.printSettings = [retiring];
            retiring.destroy();
            phase = "lifetime";
            released.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer released: Timer {
        interval: 60
        onTriggered: {
            try {
                verify(retiring === null && choices.printSettings.length === 1 && choices.printSettings[0].name === "Retained λ",
                    "stored_native_snapshot_survives_source_wrapper_destruction");
                phase = "original_header";
                Editor.PrintSettingsFilterSession.storeFilter(Native.ProjectInfo.activePrintSetting.id, secondPrinterName, materialName);
                const component = Qt.createComponent("qrc:/lib/PrintSettings/Editor/qml/SelectPage/PrintSettingsFilterHeader.qml");
                verify(component.status === Component.Ready, "original_filter_header_component_ready");
                header = component.createObject(check.contentItem, {printSettings:choices.printSettings,width:check.width,showItemCounts:true});
                verify(header, "original_filter_header_created");
                header.requestReleaseFocus.connect(() => ++releases);
                header.actionButtonClicked.connect(() => ++actions);
                settle.start();
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer settle: Timer {
        interval: 200
        onTriggered: {
            try {
                verify(header.printerTypeFilter === secondPrinterName && header.materialNameFilter === materialName,
                    "original_controls_restore_filters_for_active_profile");
                const printer = descendants(header, item => item.objectName === "_printerTypeFilter")[0];
                const material = descendants(header, item => item.objectName === "_materialNameFilter")[0];
                verify(printer && material && printer.count > 2 && material.count > 2, "original_controls_consume_native_choice_models");
                printer.currentIndex = 0;
                printer.activated(0);
                const session = Editor.PrintSettingsFilterSession;
                verify(session.hasStoredFilter(Native.ProjectInfo.activePrintSetting.id)
                    && session.storedPrinterTypeFilter() === header.printerTypeFilter
                    && session.storedMaterialFilter() === "All Materials", "original_printer_activation_stores_reset_material_filter");
                const index = Array.from(material.model).findIndex(row => row.text === originals[1].materialName);
                verify(index >= 0, "current_printer_material_option");
                material.currentIndex = index;
                material.activated(index);
                verify(session.storedMaterialFilter() === header.materialNameFilter && releases === 2,
                    "original_material_activation_stores_filter_and_releases_focus");
                header.actionButton.clicked();
                verify(actions === 1, "original_header_action_signal");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === active,
                    "filter_controls_preserve_active_project");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval:360000; running:true; onTriggered:check.fail("timeout") }
}
