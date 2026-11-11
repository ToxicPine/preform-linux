import QtQml
import PrintSettings 1.0 as Settings
import PreFormPluginManager 1.0 as Plugins
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingsEditorSession session: Native.PrintSettingsEditorSession {}
    readonly property Native.PrintSettingsCatalog catalog: Native.PrintSettingsCatalog { registry: Settings.Registry }
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string phase: "initial"
    property var events: []
    property var observed: ({})
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function path(name) { return argument("--test-root") + name; }
    function verify(condition, code) { if (!condition) throw code; }
    function names(profile) { return Array.from(profile.algorithmProfiles, value => value.name).join(","); }
    function take() { const result = events.join(","); events = []; return result; }
    function generated(profile, name) {
        const machine = Plugins.Manager.qml_createMachineTypeModel(profile.machineTypeIdAndCapabilities);
        const factory = Plugins.Manager.qml_getMaterialFactory(machine);
        const result = factory.qml_makeAlgorithmProfile(profile.qml_reduceToKnobs(), machine, Settings.AlgorithmProfileType.SupportGeneration);
        verify(result && result.type === Settings.AlgorithmProfileType.SupportGeneration, "native_algorithm_created");
        result.name = name;
        result.description = "Algorithm fixture λ";
        return result;
    }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_algorithms",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,events,observed}));
        Qt.exit(1);
    }
    onTriggered: {
      try {
        const mine = catalog.sourceTabs[0], officialTab = catalog.sourceTabs[1];
        if (argument("--mode") === "verify") {
            phase = "reload";
            const saved = catalog.profiles(mine);
            verify(saved.length === 1 && saved[0].name === "Algorithms λ" && names(saved[0]) === "Final α",
                "native_algorithms_survive_restart");
            verify(saved[0].algorithmProfiles[0].description === "Replacement description β",
                "native_algorithm_value_survives_restart");
            session.printSettingsRegistry = Settings.Registry;
            session.printSettingsApi = Settings.API;
            verify(session.qml_getImportErrorMessage(path("final.fps")) === ""
                && !session.qml_doesPrintSettingConflict(path("final.fps")), "native_algorithm_export_reloads_equal");
            Qt.exit(0); return;
        }
        const official = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
        verify(official && resolver.error === "" && official.algorithmProfiles.length === 0, "native_material_fixture");
        const source = official.qml_copyAndMakeCustom();
        source.name = "Algorithms λ";
        const first = generated(source, "First α"), second = generated(source, "Second β"), absent = generated(source, "Absent");
        verify(!first.qml_matchesId(second), "native_algorithms_have_distinct_ids");
        session.qml_editPublicFields(source);
        verify(session.eraseAlgorithmProfile(null, first) === "" && session.isEditingPublicFields, "null_erase_preserves_editing");
        verify(session.saveAlgorithmProfile(source, first) === "" && session.isSelecting
            && names(source) === "" && session.selectedPrintSetting === source, "unconfigured_save_leaves_values_and_exits_editing");
        session.qml_editPublicFields(source);
        verify(session.saveAlgorithmProfile(null, first) === "" && session.isSelecting, "null_save_exits_editing");
        session.printSettingsRegistry = Settings.Registry;
        session.printSettingsApi = Settings.API;
        session.qml_applyPrintSettingOnExit(source);
        session.qml_editPublicFields(source);
        source.algorithmProfilesChanged.connect(() => events.push("inputAlgorithms"));
        for (const name of ["stateChanged","selectedPrintSettingChanged","selectedAlgorithmProfileChanged",
            "selectedSourceTabChanged","printSettingToApplyOnExitChanged"])
            session[name].connect(() => events.push(name));
        phase = "append";
        verify(session.saveAlgorithmProfile(source, first) === "" && names(source) === "First α"
            && names(session.printSettingToApplyOnExit) === "First α" && session.isSelecting
            && session.selectedPrintSetting === source && !session.selectedAlgorithmProfile,
            "save_appends_native_algorithm_and_refreshes_matching_pending");
        verify(take() === "inputAlgorithms,printSettingToApplyOnExitChanged,stateChanged", "save_signal_order");
        phase = "replace";
        session.qml_selectSourceTab(officialTab);
        session.qml_editPublicFields(source);
        take();
        const revised = first.qml_clone();
        revised.name = "Revised α";
        revised.description = "Replacement description β";
        verify(revised.qml_matchesId(first), "native_clone_preserves_algorithm_id");
        verify(session.saveAlgorithmProfile(source, revised) === "" && names(source) === "Revised α"
            && source.algorithmProfiles[0].description === revised.description
            && session.selectedSourceTab.qml_equals(officialTab), "save_replaces_by_id_without_switching_source");
        verify(take() === "inputAlgorithms,printSettingToApplyOnExitChanged,stateChanged", "replacement_signal_order");
        verify(session.saveAlgorithmProfile(source, second) === "" && names(source) === "Revised α,Second β"
            && names(session.printSettingToApplyOnExit) === names(source), "append_preserves_existing_native_values_and_order");
        take();
        const unrelated = official.qml_copyAndMakeCustom();
        session.qml_applyPrintSettingOnExit(unrelated);
        take();
        verify(session.saveAlgorithmProfile(source, revised) === ""
            && session.printSettingToApplyOnExit.qml_equalTo(unrelated) && take() === "inputAlgorithms",
            "algorithm_save_preserves_unrelated_pending_value");
        session.qml_applyPrintSettingOnExit(source);
        take();
        phase = "failure";
        verify(session.qml_addConfigurableSourceDir(path("read-only")) === "", "read_only_source_added");
        const readonlyTab = session.sourceTabs[2];
        session.qml_selectSourceTab(readonlyTab);
        session.qml_editPublicFields(source);
        take();
        const pending = session.printSettingToApplyOnExit;
        const failed = second.qml_clone();
        failed.name = "Failed change";
        const failure = session.saveAlgorithmProfile(source, failed);
        observed = {emptyDiagnostic:failure === "", editing:session.isEditingPublicFields,
            selected:session.selectedPrintSetting === source, pending:session.printSettingToApplyOnExit.qml_equalTo(pending),
            inputNames:names(source), pendingNames:names(pending)};
        verify(failure !== "" && session.isEditingPublicFields
            && session.selectedPrintSetting === source && session.printSettingToApplyOnExit.qml_equalTo(pending)
            && names(source) === "Revised α,Second β" && names(pending) === names(source)
            && take() === "", "failed_native_store_preserves_input_pending_and_state");
        verify(session.eraseAlgorithmProfile(source, first) !== "" && session.isEditingPublicFields
            && names(source) === "Revised α,Second β" && session.printSettingToApplyOnExit.qml_equalTo(pending)
            && take() === "", "failed_algorithm_erasure_preserves_native_values_and_state");
        session.qml_selectSourceTab(mine);
        take();
        phase = "erase";
        verify(session.eraseAlgorithmProfile(source, absent) === "" && names(source) === "Revised α,Second β"
            && take() === "", "absent_algorithm_erase_is_a_noop");
        verify(session.eraseAlgorithmProfile(source, second) === "" && names(source) === "Revised α"
            && session.isEditingPublicFields && session.selectedPrintSetting === source
            && session.printSettingToApplyOnExit.qml_equalTo(pending) && names(pending) === "Revised α,Second β"
            && take() === "inputAlgorithms", "erase_preserves_state_selection_and_original_pending_snapshot");
        verify(session.eraseAlgorithmProfile(source, revised) === "" && names(source) === ""
            && names(catalog.profiles(mine)[0]) === "" && take() === "inputAlgorithms", "erase_all_algorithms_persists_empty_native_vector");
        revised.name = "Final α";
        phase = "final";
        verify(session.saveAlgorithmProfile(source, revised) === "" && names(source) === "Final α"
            && names(session.printSettingToApplyOnExit) === "Final α" && session.isSelecting,
            "save_after_erasure_refreshes_pending_and_exits_editing");
        verify(session.exportPrintSetting(path("final.fps"), source) === "", "native_algorithm_export");
        verify(session.removeSourceTab(readonlyTab) === "", "read_only_source_removed");
        Qt.exit(0);
      } catch(error) {fail(error);}
    }
}
