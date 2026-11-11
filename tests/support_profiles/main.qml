import QtQuick
import Common 1.0 as Common
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as PrintSettings
import NativeSupportProfilesFixture 1.0

Item {
    id: check
    Component.onCompleted: Qt.callLater(execute)
    readonly property SupportProfilesFixture fixture: SupportProfilesFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property QtObject paths: Common.Paths
    readonly property QtObject profiles: Native.SupportProfilesController
    readonly property QtObject tracker: Native.SupportSettingsTracker
    property string phase: "setup"
    property var notifications: []
    property QtObject view
    function verify(value, code) { if (!value) throw code; }
    function option(name) { const args = Qt.application.arguments; return args[args.indexOf(name) + 1]; }
    function diameter(value) { return value.getKeyValuePairs().Material_Supports.contactDiameter_mm; }
    function edit(value) {
        const machine = Plugins.Manager.qml_createMachineTypeModel(Native.ProjectInfo.activePrintSetting.machineTypeIdAndCapabilities);
        const factory = Plugins.Manager.qml_getMaterialFactory(machine);
        const profile = factory.qml_makeLiveSupportSettingsAlgorithmProfile(tracker.supportSettings, "", "");
        profile.qml_setPublicFieldValue("Support_Settings", "touchpoint_size_mm", value);
        tracker.setSupportSettings(factory.qml_reduceToKnobs(profile));
    }
    function near(left, right) { return Math.abs(left - right) < 0.000001; }
    function execute() {
        try {
            const root = option("--test-root");
            verify(fixture.save(profiles, root + "contract.json"), "save_contract");
            verify(Lib.AppState.supportProfilesController === profiles, "app_state_identity");
            const path = paths.dataFilename("supportProfiles.json", "SupportProfiles");
            const mode = option("--mode");
            if (mode === "unavailable") {
                verify(!profiles.profilesAvailable && profiles.profiles.length === 0, "malformed_registry_disabled");
                verify(profiles.qml_saveCurrentAsProfile("X", "") === "", "unavailable_save");
                verify(!profiles.qml_applyProfile("invalid") && !profiles.qml_updateProfile("invalid") && !profiles.qml_deleteProfile("invalid") && !profiles.qml_renameProfile("invalid", "X"), "unavailable_actions");
                Qt.quit(); return;
            }
            verify(profiles.profilesAvailable, "registry_available");
            const setting = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            Native.ProjectCommands.changeActivePrintSettingWithAutoPrinterSelection(setting);
            const machine = Plugins.Manager.qml_createMachineTypeModel(setting.machineTypeIdAndCapabilities);
            const factory = Plugins.Manager.qml_getMaterialFactory(machine);
            const defaultProfile = factory.qml_makeAlgorithmProfile(setting.qml_reduceToKnobs(), machine, PrintSettings.AlgorithmProfileType.SupportGeneration);
            tracker.defaultKnobs = factory.qml_reduceToKnobs(defaultProfile);
            if (mode === "reload" || mode === "metadata_update") {
                verify(profiles.profiles.length === 1 && profiles.profiles[0].name === "Renamed λ 🦷", "persisted_metadata");
                verify(profiles.selectedProfileId === "", "selection_not_persisted");
                verify(profiles.qml_applyProfile(profiles.profiles[0].id), "reload_apply");
                verify(near(diameter(tracker.supportSettings), 0.53), "persisted_native_settings");
                if (mode === "metadata_update") verify(profiles.qml_updateProfile(profiles.profiles[0].id), "update_loaded_metadata");
                Qt.quit(); return;
            }
            verify(profiles.profiles.length === 0 && profiles.selectedProfileId === "" && !profiles.differsFromSelection, "initial_state");
            phase = "original_list";
            const component = Qt.createComponent("qrc:/lib/SLA/UI/qml/SupportFlyout/SupportProfileList.qml", Component.PreferSynchronous);
            verify(component.status === Component.Ready, "original_list_component");
            view = component.createObject(check, {width:400,rows:[],selectedProfileId:"",renamingProfileId:"",editingEnabled:true});
            verify(view !== null, "original_list_created");
            view.rows = Qt.binding(function() { return [{profileId:"",name:"Default",isDefault:true}].concat(profiles.profiles.map(function(profile) { return {profileId:profile.id,name:profile.name,isDefault:false}; })); });
            view.selectedProfileId = Qt.binding(function() { return profiles.selectedProfileId; });
            view.rowClicked.connect(function(row) { if (row.isDefault) profiles.qml_selectDefault(); else profiles.qml_applyProfile(row.profileId); });
            view.renameConfirmed.connect(function(id, name) { profiles.qml_renameProfile(id, name); });
            view.deleteRequested.connect(function(id) { profiles.qml_deleteProfile(id); });
            profiles.selectedProfileChanged.connect(function() { notifications.push("selected"); });
            profiles.selectionKnobsChanged.connect(function() { notifications.push("selection"); });
            profiles.differsFromSelectionChanged.connect(function() { notifications.push("differs"); });
            profiles.profilesChanged.connect(function() { notifications.push("profiles"); });
            phase = "save";
            edit(0.47);
            verify(profiles.differsFromSelection, "edited_default_differs");
            notifications = [];
            const first = profiles.qml_saveCurrentAsProfile("Supports λ 🦷", "First\n日本語");
            verify(first.length > 0 && profiles.profiles.length === 1 && profiles.selectedProfileId === first, "saved_profile_selected");
            verify(profiles.profiles[0].description === "First\n日本語", "saved_description");
            verify(!profiles.differsFromSelection, "saved_snapshot_matches_current");
            verify(view.rows.length === 2 && view.selectedProfileId === first, "original_list_tracks_save");
            verify(JSON.stringify(notifications) === JSON.stringify(["profiles","selected","selection","differs"]), "save_notifications");
            const snapshot = profiles.selectionKnobs;
            edit(0.53);
            verify(profiles.differsFromSelection && near(diameter(snapshot), 0.47), "snapshot_independent");
            phase = "reset";
            profiles.qml_resetToSelection();
            verify(!profiles.differsFromSelection && near(diameter(tracker.supportSettings), 0.47), "reset_to_profile");
            edit(0.53);
            verify(profiles.qml_updateProfile(first.toUpperCase()), "update_canonical_id");
            verify(profiles.selectedProfileId === first && !profiles.differsFromSelection && near(diameter(profiles.selectionKnobs), 0.53), "updated_snapshot");
            view.renameConfirmed(first, "Renamed λ 🦷");
            verify(profiles.profiles[0].name === "Renamed λ 🦷" && profiles.profiles[0].description === "First\n日本語", "rename_preserves_description");
            phase = "multiple";
            const second = profiles.qml_saveCurrentAsProfile("Second", "Other");
            verify(second !== first && profiles.profiles.length === 2 && profiles.profiles[0].id === first && profiles.profiles[1].id === second, "insertion_order");
            verify(profiles.qml_applyProfile(first), "apply_other");
            view.deleteRequested(second);
            verify(profiles.profiles.length === 1 && profiles.selectedProfileId === first && view.rows.length === 2, "delete_unselected");
            for (const id of ["invalid", "{00000000-0000-0000-0000-000000000000}", second]) {
                verify(!profiles.qml_applyProfile(id) && !profiles.qml_updateProfile(id) && !profiles.qml_renameProfile(id, "X") && !profiles.qml_deleteProfile(id), "unknown_id_rejected");
            }
            phase = "write_failure";
            const before = fixture.read(path);
            verify(fixture.blockWrites(path, true), "block_writes");
            notifications = [];
            verify(profiles.qml_saveCurrentAsProfile("Lost", "") === "" && !profiles.qml_updateProfile(first) && !profiles.qml_renameProfile(first, "Lost") && !profiles.qml_deleteProfile(first), "failed_mutations_rejected");
            verify(profiles.profiles.length === 1 && profiles.profiles[0].name === "Renamed λ 🦷" && profiles.selectedProfileId === first && notifications.length === 0, "failed_mutations_rollback");
            verify(fixture.blockWrites(path, false) && fixture.read(path) === before, "original_file_preserved");
            phase = "default";
            const selectedDiameter = diameter(tracker.supportSettings);
            view.rowClicked({isDefault:true});
            verify(profiles.selectedProfileId === "" && !profiles.differsFromSelection && !tracker.differsFromDefaults, "default_selection_resets");
            edit(selectedDiameter);
            profiles.qml_resetToSelection();
            verify(!tracker.differsFromDefaults, "default_reset");
            verify(profiles.qml_applyProfile(first), "reselect_before_material_change");
            const thinner = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.05});
            Native.ProjectCommands.changeActivePrintSettingWithAutoPrinterSelection(thinner);
            verify(profiles.selectedProfileId === "" && profiles.profiles.length === 1, "material_change_clears_selection");
            verify(fixture.report({path:path, id:first}, root + "result.json"), "save_result");
            Qt.quit();
        } catch (code) {
            console.error(JSON.stringify({event:"support_profiles_failed",phase:phase,code:typeof code === "string" ? code : "qml_exception",line:typeof code === "string" ? 0 : code.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
