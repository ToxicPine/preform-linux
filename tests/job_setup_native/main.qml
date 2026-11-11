import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property QtObject foreign: QtObject {}
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    property var owner
    property QtObject retiredScene
    property QtObject retiredProfile
    property string phase: "native_scene"
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_native",
            code: typeof error === "string" ? error : "qml_exception", phase,
            factoryCode: factory.error, resolverCode: resolver.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const original = Native.ProjectInfo.activeKnobs.material_Scene;
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const scene = factory.copySceneKnobs(original);
            verify(scene && scene !== original && factory.error === "", "owning_native_scene_copy");
            verify(factory.sceneKnobsEqual(original, scene) && factory.error === "", "copied_scene_value_equal");
            verify(scene.identifier_materialCode === original.identifier_materialCode
                && scene.identifier_machineTypeId === original.identifier_machineTypeId
                && scene.identifier_persistentPrintSettingUUID === original.identifier_persistentPrintSettingUUID,
                "copied_native_scene_identity");
            const profile = factory.scenePrintSetting(scene);
            verify(profile && factory.error === "" && String(profile.id) === activeId,
                "registry_resolves_supplied_scene");
            verify(factory.upstreamVersion() === "3.64.2" && factory.error === "", "pinned_upstream_short_version");
            factory.copySceneKnobs(foreign);
            verify(factory.error === "NativeMaterialSceneCopyFailed", "foreign_scene_rejected");
            factory.sceneKnobsEqual(scene, foreign);
            verify(factory.error === "NativeJobSetupComparisonFailed", "foreign_comparison_rejected");
            verify(factory.sceneKnobsEqual(original, scene) && factory.error === "", "error_recovery");
            const alternate = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: original.identifier_materialCode === "FLGPBK05" ? "FLGPWH05" : "FLGPBK05",
                layer_thickness_mm: 0.1});
            verify(alternate && resolver.error === "", "alternate_native_profile");
            const alternateScene = factory.copySceneKnobs(alternate.qml_reduceToKnobs().material_Scene);
            const resolvedAlternate = factory.scenePrintSetting(alternateScene);
            verify(alternateScene && resolvedAlternate && factory.error === ""
                && !factory.sceneKnobsEqual(scene, alternateScene)
                && String(resolvedAlternate.id) === String(alternate.id)
                && String(resolvedAlternate.id) !== activeId,
                "lookup_uses_supplied_scene_instead_of_active_project");
            phase = "support_groups";
            const source = resolver.supportKnobs(profile);
            const copy = resolver.supportKnobs(profile);
            verify(source && copy && source !== copy && resolver.error === "", "independent_native_support_copies");
            verify(factory.supportKnobsEqual(source, copy) && factory.error === "", "full_support_values_equal");
            const defaults = resolver.supportDefaults(profile);
            verify(resolver.error === "", "native_support_defaults");
            const baseline = resolver.applySupportOverrides(source, defaults, false);
            verify(baseline && resolver.error === "", "normalized_support_defaults");
            // Each change targets a different one of the five native groups.
            // Comparing only Material_Supports would miss the latter two cases.
            for (const changes of [
                {density: defaults.density + 0.2},
                {labelRaft: !defaults.labelRaft},
                {internalSupports: !defaults.internalSupports}
            ]) {
                const changed = resolver.applySupportOverrides(baseline, Object.assign({}, defaults, changes), false);
                verify(changed && resolver.error === "" && !factory.supportKnobsEqual(baseline, changed)
                    && factory.error === "", "changed_support_group_detected");
                if (!("density" in changes)) {
                    verify(JSON.stringify(baseline.getKeyValuePairs().Material_Supports)
                        === JSON.stringify(changed.getKeyValuePairs().Material_Supports),
                        "nonmaterial_group_changes_are_independently_compared");
                }
                verify(factory.supportKnobsEqual(source, copy), "comparison_preserves_native_inputs");
            }
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId,
                "native_operations_preserve_project");
            phase = "lifetime";
            owner = factoryComponent.createObject(check);
            retiredScene = owner.copySceneKnobs(scene);
            retiredProfile = owner.scenePrintSetting(retiredScene);
            verify(retiredScene && retiredProfile && owner.error === "", "independent_owned_native_values");
            owner.destroy();
            release.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer release: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(retiredScene === null && retiredProfile === null, "native_copies_released_with_owner");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
