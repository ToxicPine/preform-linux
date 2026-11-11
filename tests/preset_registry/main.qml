import QtQml
import Presets 1.0 as Presets
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property string customId: "{4d2a150b-d7cc-4bd6-a2f3-b70908f260da}"
    readonly property Native.PresetFactory factory: Native.PresetFactory {}
    property string phase: "initial"
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error(JSON.stringify({event:"test_failure",case:"preset_registry",phase:check.phase,code:"deadline"}));
            Qt.exit(1);
        }
    }

    function verify(condition, code) {
        if (!condition)
            throw code;
    }

    function value(result) {
        verify(result && result.succeeded() && result.error() === "", "preset_operation_failed");
        verify(result.value() && result.value() === result.value(), "creation_result_changed_its_object_identity");
        return result.value();
    }

    function rejected(result) {
        verify(result && !result.succeeded() && result.value() === null && result.error().length > 0, "invalid_preset_operation_succeeded");
    }

    function document(first) {
        const data = JSON.parse(JSON.stringify(first.data));
        data.id = customId;
        data.name = "模型 – custom preset";
        data.extension = {retained: [true, "зубы", 17]};
        data.templateName = "Untrusted extension value";
        return data;
    }

    onTriggered: {
        try {
            const registry = Presets.Registry;
            const initialProfile = String(Native.ProjectInfo.activePrintSetting.id);
            const initialMachine = Native.ProjectInfo.activeMachineTypeId;
            const defaults = registry.getDefaultPresets();
            verify(defaults.length === 26, "the_shipped_preset_catalog_is_incomplete");
            const seen = new Set();
            for (const preset of defaults) {
                verify(!seen.has(preset.id), "duplicate_default_preset_uuid");
                seen.add(preset.id);
                verify(registry.isDefaultPreset(preset.id) && registry.isKnownPreset(preset.id)
                    && !registry.isCustomPreset(preset.id), "incorrect_default_preset_classification");
                const found = registry.findDefaultPreset(preset.id);
                verify(found && found !== preset && found.id === preset.id && found.name === preset.name, "default_lookup_lost_its_snapshot_or_identity");
                verify(registry.findCustomPreset(preset.id) === null, "default_leaked_into_the_custom_namespace");
                const baseline = value(factory.resolve(preset.data));
                const legacy = {density: -1, arbitrary: true};
                verify(JSON.stringify(found.qml_applyLegacySupportSettingsOverrides(legacy))
                    === JSON.stringify(baseline.qml_applyLegacySupportSettingsOverrides(legacy))
                    && found.qml_bp2Optimized() === baseline.qml_bp2Optimized()
                    && String(found.qml_getPrintSetting().id) === String(baseline.qml_getPrintSetting().id), "registry_snapshot_lost_native_profile_or_cached_support_settings");
            }
            for (const boundary of [[0, "Form 4B"], [6, "Form 4BL"], [12, "Form 3B"], [17, "Form 3BL"], [22, "Form 2"]]) {
                verify(defaults[boundary[0]].name === "Orthodontic Models"
                    && defaults[boundary[0]].data.GlobalSettings.machine_type === boundary[1], "the_upstream_catalog_order_changed");
            }
            const first = defaults[0];
            verify(first.id === "{7dec6db4-7428-493c-afda-9a1ffa39b447}"
                && defaults[25].name === "Surgical Guides", "unexpected_catalog_endpoints");
            verify(registry.getDefaultPresets()[0] !== first, "catalog_calls_reused_a_disposable_wrapper");
            verify(registry.getWorkingPreset() === null
                && String(registry.qml_getWorkingPresetId()) === "{00000000-0000-0000-0000-000000000000}", "working_preset_was_persisted_or_not_initialized_empty");
            verify(JSON.stringify(registry.segmentData(null)) === "{}", "null_preset_analytics_are_not_empty");
            let notifications = 0;
            registry.workingPresetChanged.connect(() => { notifications += 1; });
            registry.setWorkingPreset(first);
            const working = registry.getWorkingPreset();
            verify(working && working !== first && working.id === first.id
                && String(registry.qml_getWorkingPresetId()) === first.id, "working_preset_was_not_snapshotted");
            registry.setWorkingPreset(first);
            registry.setWorkingPreset(null);
            registry.setWorkingPreset(null);
            verify(notifications === 4 && registry.getWorkingPreset() === null, "working_preset_notification_behavior_differs");

            const args = Qt.application.arguments;
            check.phase = args[args.indexOf("--registry-phase") + 1];
            if (phase === "draft" || phase === "save" || phase === "corrupt" || phase === "blocked") {
                const data = document(first);
                const draft = value(registry.makeCustomPreset(data));
                verify(draft.id === customId && !registry.isKnownPreset(customId)
                    && registry.getCustomPresets().length === 0, "making_a_draft_modified_the_registry");
                const segment = registry.segmentData(draft);
                verify(segment.templateName === first.name && segment.id === data.id
                    && segment.extension.retained[1] === "зубы", "preset_analytics_lost_source_data_or_template_attribution");
                const unknown = document(first);
                unknown.templateId = "{80b97168-11a0-442a-b371-27aa4ece78d9}";
                verify(registry.segmentData(value(registry.makeCustomPreset(unknown))).templateName === "unknown", "an_unknown_template_received_another_template_s_name");
                if (phase === "corrupt" || phase === "blocked") {
                    rejected(registry.saveCustomPreset(data));
                    verify(registry.getCustomPresets().length === 0, "an_unreadable_store_acquired_a_saved_preset");
                } else if (phase === "save") {
                    const saved = value(registry.saveCustomPreset(data));
                    verify(saved.id === customId && registry.isKnownPreset(customId)
                        && registry.isCustomPreset(customId) && !registry.isDefaultPreset(customId), "custom_preset_was_not_registered");
                    const second = document(first);
                    second.id = "{e02acd6e-6c38-4b7e-96f2-1d19480843ce}";
                    second.name = "Second custom preset";
                    value(registry.saveCustomPreset(second));
                    const old = registry.findCustomPreset(customId);
                    registry.setWorkingPreset(old);
                    const beforeSave = notifications;
                    data.name = "Updated custom preset";
                    value(registry.saveCustomPreset(data));
                    const updated = registry.getCustomPresets();
                    verify(updated.length === 2 && updated[0].id === customId && updated[1].id === second.id
                        && registry.findCustomPreset(customId).name === data.name, "saving_an_existing_uuid_appended_or_reordered_the_catalog");
                    verify(old.name === "模型 – custom preset"
                        && registry.getWorkingPreset().name === old.name && notifications === beforeSave, "replacing_a_registry_entry_changed_retained_or_working_snapshots");
                    const invalid = JSON.parse(JSON.stringify(data));
                    invalid.GlobalSettings.material.print_setting = "MISSING_PROFILE_FOR_TESTS";
                    rejected(registry.saveCustomPreset(invalid));
                    verify(registry.findCustomPreset(customId).name === data.name, "rejected_save_changed_the_cached_preset");
                    verify(!registry.deleteCustomPreset("{80b97168-11a0-442a-b371-27aa4ece78d9}"), "unknown_uuid_deletion_succeeded");
                    verify(registry.deleteCustomPreset(second.id) && registry.getCustomPresets().length === 1, "deleting_another_preset_changed_the_remaining_catalog");

                }
            } else if (phase === "references" || phase === "delete") {
                const custom = registry.getCustomPresets();
                verify(custom.length === 1 && custom[0].id === customId
                    && custom[0].name === "Updated custom preset" && custom[0].data.extension.retained[1] === "зубы", "custom_preset_did_not_survive_a_process_restart");
                verify(typeof custom[0].data.GlobalSettings === "string"
                    && typeof custom[0].data.ModelSettings === "string"
                    && custom[0].overview[4].value === "Form 4B", "relative_references_were_replaced_or_incorrectly_loaded");
                verify(String(custom[0].qml_getPrintSetting().id) === String(first.qml_getPrintSetting().id), "a_referenced_preset_selected_another_profile");
                if (phase === "delete") {
                    registry.setWorkingPreset(custom[0]);
                    verify(registry.deleteCustomPreset(customId) && !registry.deleteCustomPreset(customId), "custom_deletion_or_repeated_deletion_result_differs");
                    verify(registry.getCustomPresets().length === 0 && !registry.isKnownPreset(customId)
                        && registry.getWorkingPreset().name === custom[0].name && custom[0].name === "Updated custom preset", "deleting_a_preset_destroyed_retained_snapshots_or_changed_the_working_preset");
                }
            } else if (phase === "empty") {
                verify(registry.getCustomPresets().length === 0 && !registry.isKnownPreset(customId), "deleted_preset_returned_after_restart");
            } else throw "unknown_registry_phase";
            verify(String(Native.ProjectInfo.activePrintSetting.id) === initialProfile
                && Native.ProjectInfo.activeMachineTypeId === initialMachine, "preset_registry_operations_changed_the_active_print_project");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event:"test_failure",case:"preset_registry",phase,
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
