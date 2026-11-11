import QtQml
import QtCore
import Presets 1.0 as Presets
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PresetFactory factory: Native.PresetFactory {}
    readonly property Settings diagnostic: Settings {
        location: Qt.application.arguments[Qt.application.arguments.indexOf("--test-root") + 1] + "native.ini"
    }
    readonly property Timer deadline: Timer {
        interval: 120000
        running: true
        onTriggered: {
            console.error(JSON.stringify({event: "test_failure", case: "preset_edit", code: "deadline"}));
            Qt.exit(1);
        }
    }

    function verify(condition, code) {
        if (!condition)
            throw code;
    }

    function value(result) {
        if (result && !result.succeeded()) {
            const nativeCode = result.error();
            diagnostic.setValue("preset_creation", nativeCode);
            diagnostic.sync();
            console.error(JSON.stringify({event: "preset_creation_rejected", case: "preset_edit", code: /^[A-Za-z0-9_]+$/.test(nativeCode) ? nativeCode : "native_validation_failed"}));
        }
        verify(result && result.succeeded() && result.error() === "", "preset_creation_failed");
        return result.value();
    }

    onTriggered: {
        try {
            const registry = Presets.Registry;
            verify(registry.getDefaultPresets().length === 26, "default_preset_catalog_incomplete");
            const sourceProfile = String(Native.ProjectInfo.activePrintSetting.id);
            const sourceMachine = Native.ProjectInfo.activeMachineTypeId;
            const args = Qt.application.arguments;
            const root = args[args.indexOf("--test-root") + 1];
            const path = decodeURIComponent(root.replace(/^file:\/\//, "")) + "builtin.json";
            const preset = value(factory.resolveFromFile(path));
            verify(preset.name === "模型 λ" && preset.id === "{f0243c19-4062-41cb-a730-7b3465237fc5}", "preset_identity_changed");
            const profile = preset.qml_getPrintSetting();
            verify(profile && profile.versionedMaterialCode === "FLFMGR01" && profile.layerThicknessAsDouble === 0.16, "preset_profile_not_resolved");
            verify(preset.qml_bp2Optimized(), "bp2_selection_lost");
            const supports = preset.qml_applyLegacySupportSettingsOverrides({density: -1, untouched: "keep"});
            verify(supports.raftType === 1 && supports.labelRaft && !supports.useBreakawaySupports
                && supports.density === 0.75 && supports.pointSize === 0.4
                && !supports.internalSupports && supports.bundledSupports && supports.untouched === "keep", "support_edits_not_applied");
            const saved = value(registry.saveCustomPreset(preset.data));
            verify(saved.id === preset.id && registry.isCustomPreset(saved.id), "edited_preset_not_saved");
            const found = registry.findCustomPreset(saved.id);
            verify(found && JSON.stringify(found.data) === JSON.stringify(preset.data), "stored_document_changed");
            const unsupported = JSON.parse(JSON.stringify(preset.data));
            unsupported.ModelSettings.support_settings.support_structure_override = "Lattice";
            const rejected = factory.resolve(unsupported);
            verify(rejected && !rejected.succeeded() && rejected.value() === null, "unsupported_structure_accepted");
            unsupported.ModelSettings.support_settings.support_structure_override = "None";
            unsupported.ModelSettings.support_settings.raft_thickness_mm = 0.45;
            const outOfBounds = factory.resolve(unsupported);
            verify(outOfBounds && !outOfBounds.succeeded() && outOfBounds.value() === null, "invalid_support_bounds_accepted");
            registry.setWorkingPreset(found);
            verify(registry.getWorkingPreset().id === found.id, "edited_preset_not_working");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === sourceProfile
                && Native.ProjectInfo.activeMachineTypeId === sourceMachine, "editing_changed_active_scene");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "preset_edit", code: typeof error === "string" ? error : "unexpected_exception"}));
            Qt.exit(1);
        }
    }
}
