import QtQuick
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import NativeSupportTrackerFixture 1.0

Item {
    id: check
    readonly property SupportTrackerFixture fixture: SupportTrackerFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property var tracker: Native.SupportSettingsTracker
    property var task
    property var events: []
    property string phase: "load"
    property var modelSettings: null
    function argument(name) { const a = Qt.application.arguments; return a[a.indexOf(name) + 1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function equal(left, right) { return JSON.stringify(left.getKeyValuePairs()) === JSON.stringify(right.getKeyValuePairs()); }
    function sequence(expected, code) {
        verify(events.join(",") === expected, code);
        events = [];
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "support_tracker", phase: phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            modelSettings: modelSettings}));
        Qt.exit(1);
    }
    function edited(source, density, size) {
        const fields = source.getKeyValuePairs();
        fields.Material_Supports.touchpointDensity = density;
        fields.Material_Supports.contactDiameter_mm = size;
        const result = fixture.fromMap(source, fields);
        verify(result, "native_edited_provider");
        return result;
    }
    function snapshots() {
        phase = "snapshots";
        verify(Lib.AppState.supportSettingsTracker === tracker, "app_state_wiring");
        const defaults = tracker.defaultKnobs;
        const copy = tracker.defaultKnobs;
        verify(defaults !== copy && equal(defaults, copy), "independent_default_snapshots");
        const current = tracker.supportSettings;
        verify(current !== tracker.supportSettings && equal(current, defaults)
            && !tracker.differsFromDefaults, "initial_settings");
        verify(fixture.drop(copy), "snapshot_disposal");
        verify(equal(tracker.defaultKnobs, defaults) && equal(tracker.supportSettings, defaults),
            "snapshot_lifetime_isolated");
        tracker.defaultKnobsChanged.connect(function() { events.push("default"); });
        tracker.supportSettingsChanged.connect(function() { events.push("current"); });
        tracker.differsFromDefaultsChanged.connect(function() { events.push("differs"); });
        tracker.defaultKnobs = defaults;
        tracker.supportSettings = current;
        sequence("", "equal_values_silent");
        return defaults;
    }
    function settings(defaults) {
        phase = "settings";
        const changed = edited(defaults, 0.83, 0.67);
        tracker.supportSettings = changed;
        sequence("differs,current", "derived_notification_first");
        verify(tracker.differsFromDefaults && equal(tracker.supportSettings, changed), "override_applied");
        verify(fixture.drop(changed), "setter_source_disposal");
        verify(tracker.supportSettings.getKeyValuePairs().Material_Supports.contactDiameter_mm === 0.67,
            "setter_owns_copy");
        tracker.setSupportSettings(tracker.supportSettings);
        sequence("", "equivalent_setter_silent");
        tracker.qml_resetAffectedKnobs([{category: "Material_Supports", key: "contactDiameter_mm"}], defaults);
        sequence("differs,current", "partial_reset_notification");
        const partial = tracker.supportSettings.getKeyValuePairs().Material_Supports;
        verify(partial.contactDiameter_mm === defaults.getKeyValuePairs().Material_Supports.contactDiameter_mm
            && partial.touchpointDensity === 0.83, "partial_reset_preserves_other_fields");
        tracker.qml_resetAffectedKnobs([], defaults);
        tracker.qml_resetAffectedKnobs([{category: "Material_Supports", key: "touchpointDensity"}], null);
        tracker.qml_loadSettingsFromModel(null);
        sequence("", "empty_and_null_noops");
        tracker.qml_reset();
        sequence("differs,current", "reset_notification");
        verify(equal(tracker.supportSettings, defaults) && !tracker.differsFromDefaults, "reset_defaults");
        tracker.qml_reset();
        sequence("", "already_reset_silent");
    }
    function conveniences(defaults) {
        phase = "conveniences";
        const fields = defaults.getKeyValuePairs();
        const generators = ["v03_enabled", "v02_minimaSupportsEnabled", "v02_minimaBlueNoiseSupportsEnabled",
            "v02_stiffnessCalculatorSupportsEnabled", "v02_needinessSupportsEnabled"];
        for (const key of generators) fields.Neediness[key] = false;
        tracker.supportSettings = fixture.fromMap(defaults, fields);
        verify(!tracker.isAnyTouchpointGeneratorEnabled, "all_generators_disabled");
        for (const key of generators) {
            fields.Neediness[key] = true;
            tracker.supportSettings = fixture.fromMap(defaults, fields);
            verify(tracker.isAnyTouchpointGeneratorEnabled, "generator_" + key);
            fields.Neediness[key] = false;
        }
        fields.Material_Supports.contactDiameter_mm = 0.61;
        fields.Neediness.v03_touchtipDiameter_mm = 0.37;
        fields.SupportGeneration.internalSupports_enabled = false;
        fields.SupportRaft.raftType = "None";
        tracker.supportSettings = fixture.fromMap(defaults, fields);
        verify(!tracker.isInternalSupportsEnabled && tracker.isOnBuildPlatform
            && tracker.touchpointSize_mm === 0.61, "legacy_effective_values");
        fields.Neediness.v03_enabled = true;
        fields.SupportGeneration.internalSupports_enabled = true;
        fields.SupportRaft.raftType = "Full Raft";
        tracker.supportSettings = fixture.fromMap(defaults, fields);
        verify(tracker.isInternalSupportsEnabled && !tracker.isOnBuildPlatform
            && tracker.touchpointSize_mm === 0.37, "v03_effective_values");
        verify(tracker.pointSizeGeneralWarningThreshold === fields.Material_Supports.minimumContactDiameterGentleWarning_mm,
            "gentle_warning_threshold");
        tracker.qml_reset();
        events = [];
    }
    function volumes(defaults) {
        phase = "volumes";
        verify(commands.duplicateBuildVolume(0) === 1 && Native.ProjectInfo.buildVolumeCount === 2, "duplicate_volume");
        commands.switchToBuildVolume(0);
        const first = edited(defaults, 0.81, 0.63);
        const second = edited(defaults, 0.92, 0.72);
        tracker.supportSettings = first;
        commands.switchToBuildVolume(1);
        verify(equal(tracker.supportSettings, tracker.defaultKnobs), "new_volume_defaults");
        tracker.supportSettings = second;
        commands.switchToBuildVolume(0);
        verify(equal(tracker.supportSettings, first), "restore_first_volume");
        commands.switchToBuildVolume(1);
        verify(equal(tracker.supportSettings, second), "restore_second_volume");
        tracker.qml_reset();
        commands.switchToBuildVolume(0);
        commands.switchToBuildVolume(1);
        verify(equal(tracker.supportSettings, tracker.defaultKnobs), "reset_clears_stored_override");
        commands.switchToBuildVolume(0);
        const baseline = edited(defaults, 0.76, 0.48);
        events = [];
        tracker.defaultKnobs = baseline;
        sequence("differs,default,differs,current", "baseline_notification_order");
        verify(equal(tracker.supportSettings, baseline) && !tracker.differsFromDefaults, "new_baseline_resets_override");
        commands.switchToBuildVolume(1);
        commands.switchToBuildVolume(0);
        verify(equal(tracker.supportSettings, tracker.defaultKnobs), "baseline_clears_stored_override");
        const profile = resolver.resolve({machine_type_id: "FORM-4-0", versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.05});
        verify(profile && commands.changePrintSetting(0, profile), "change_native_profile");
        verify(equal(tracker.defaultKnobs, resolver.supportKnobs(Native.ProjectInfo.activePrintSetting)),
            "native_profile_refreshes_defaults");
    }
    function model() {
        phase = "model";
        const scene = Native.ProjectInfo.scene;
        const supports = scene.qml_modelIdToModel(scene.modelIds[0]).supports;
        verify(supports && supports.numContactLocations() > 0, "supported_model");
        tracker.supportSettings = edited(tracker.defaultKnobs, 0.41, 0.29);
        tracker.qml_loadSettingsFromModel(supports);
        const material = tracker.supportSettings.getKeyValuePairs().Material_Supports;
        modelSettings = {density: material.touchpointDensity, pointSize_mm: material.contactDiameter_mm};
        // The server's support request stores floats; knob getters expose doubles.
        verify(material.touchpointDensity === Math.fround(0.79) && material.contactDiameter_mm === Math.fround(0.58),
            "model_settings_loaded");
        const snapshot = tracker.supportSettings;
        tracker.qml_loadSettingsFromModel(supports);
        verify(equal(tracker.supportSettings, snapshot), "model_settings_repeatable");
    }
    function test() {
        const defaults = snapshots();
        settings(defaults);
        conveniences(defaults);
        model();
        tracker.qml_reset();
        volumes(defaults);
        verify(fixture.save(tracker, argument("--test-root") + "contract.json"), "metadata");
        Qt.exit(0);
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); test(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 180000; running: true; onTriggered: check.fail("deadline")
    }
}
