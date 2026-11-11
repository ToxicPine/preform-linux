import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import NativeSupportProfileFixture 1.0

Timer {
    interval: 1
    running: true
    readonly property SupportProfileFixture fixture: SupportProfileFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string phase: "setup"
    function verify(value, code) { if (!value) throw code; }
    function capture(source) {
        const text = fixture.capture(Native.SceneManager, Plugins.Manager, source);
        verify(fixture.lastStatus() === 1 && text.length > 0, "capture_native_profile");
        return text;
    }
    function restore(text) {
        const result = fixture.restore(Native.SceneManager, Plugins.Manager, text);
        verify(fixture.lastStatus() === 1 && result !== null, "restore_native_profile");
        return result;
    }
    function reject(text, code) {
        verify(fixture.restore(Native.SceneManager, Plugins.Manager, text) === null && fixture.lastStatus() === 0, code);
    }
    function roundtrip(baseline, point, density, internal, raft) {
        const before = JSON.stringify(baseline.getKeyValuePairs());
        const fields = baseline.getKeyValuePairs();
        fields.Material_Supports.contactDiameter_mm = point;
        fields.Material_Supports.touchpointDensity = density;
        fields.SupportGeneration.internalSupports_enabled = internal;
        fields.SupportRaft.raftType = raft;
        const source = fixture.fromMap(baseline, fields);
        verify(source !== null, "construct_source");
        const text = capture(source);
        const expected = JSON.stringify(JSON.parse(text).public_fields);
        verify(fixture.drop(source), "dispose_source");
        let currentText = text;
        for (let index = 0; index < 3; ++index) {
            const result = restore(currentText);
            const values = result.getKeyValuePairs();
            verify(Math.abs(values.Material_Supports.contactDiameter_mm - point) < 0.000001, "point_preserved");
            verify(values.SupportGeneration.internalSupports_enabled === internal, "internal_preserved");
            verify(values.SupportRaft.raftType === raft, "raft_preserved");
            currentText = capture(result);
            verify(JSON.stringify(JSON.parse(currentText).public_fields) === expected, "public_fields_preserved");
            verify(fixture.drop(result), "dispose_restored");
        }
        verify(JSON.stringify(baseline.getKeyValuePairs()) === before, "baseline_unchanged");
        return text;
    }
    onTriggered: {
        try {
            const setting = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            Native.ProjectCommands.changeActivePrintSettingWithAutoPrinterSelection(setting);
            const baseline = Native.SupportSettingsTracker.defaultKnobs;
            verify(fixture.rejectsBoundary(Native.SceneManager, Plugins.Manager, baseline), "invalid_boundary_rejected");
            phase = "defaults";
            const identifier = "{348b0142-3383-4921-89c1-49d5903a0ea8}";
            const name = "Supports λ 🦷".repeat(64);
            const description = "First line\nSecond line: 日本語";
            const named = fixture.namedCapture(Native.SceneManager, Plugins.Manager, baseline, identifier.toUpperCase(), name, description);
            verify(fixture.lastStatus() === 1 && named.length > 0, "capture_named");
            const parsed = fixture.metadata(Native.SceneManager, named);
            verify(fixture.lastStatus() === 1 && parsed.id === identifier && parsed.name === name && parsed.description === description, "native_metadata_preserved");
            const updated = fixture.namedCapture(Native.SceneManager, Plugins.Manager, baseline, identifier, "Renamed", "Updated description");
            const updatedMetadata = fixture.metadata(Native.SceneManager, updated);
            verify(fixture.lastStatus() === 1 && updatedMetadata.id === identifier && updatedMetadata.name === "Renamed" && updatedMetadata.description === "Updated description", "update_keeps_identity");
            const generated = fixture.namedCapture(Native.SceneManager, Plugins.Manager, baseline, "", "New profile", "");
            verify(fixture.lastStatus() === 1 && fixture.metadata(Native.SceneManager, generated).id.length > 0, "new_profile_identity");
            verify(fixture.namedCapture(Native.SceneManager, Plugins.Manager, baseline, "invalid", "", "") === "" && fixture.lastStatus() === 0, "invalid_identity_rejected");
            verify(Object.keys(fixture.metadata(Native.SceneManager, "{}")).length === 0 && fixture.lastStatus() === 0, "invalid_metadata_rejected");
            phase = "defaults_roundtrip";
            const restored = restore(capture(baseline));
            verify(JSON.stringify(restored.getKeyValuePairs()) === JSON.stringify(baseline.getKeyValuePairs()), "defaults_equal");
            verify(fixture.drop(restored), "dispose_defaults");
            phase = "larger_points";
            const text = roundtrip(baseline, 0.67, 0.83, false, "None");
            phase = "smaller_points";
            roundtrip(baseline, 0.38, 1.23, true, "Full Raft");
            phase = "retarget";
            const thinner = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.05});
            Native.ProjectCommands.changeActivePrintSettingWithAutoPrinterSelection(thinner);
            const targetDefaults = Native.SupportSettingsTracker.defaultKnobs;
            const beforeRetarget = JSON.stringify(targetDefaults.getKeyValuePairs());
            const retargeted = restore(text);
            verify(JSON.stringify(JSON.parse(capture(retargeted)).public_fields) === JSON.stringify(JSON.parse(text).public_fields), "retargeted_fields_preserved");
            verify(JSON.stringify(targetDefaults.getKeyValuePairs()) === beforeRetarget, "retarget_defaults_unchanged");
            verify(fixture.drop(retargeted), "dispose_retargeted");
            phase = "malformed";
            for (const invalid of ["", "{", "{}", "[]", "null", "[".repeat(33) + "0" + "]".repeat(33)]) reject(invalid, "malformed_rejected");
            const broken = JSON.parse(text);
            broken.underlying_material = "invalid";
            reject(JSON.stringify(broken), "corrupt_material_rejected");
            broken.underlying_material = JSON.parse(text).underlying_material;
            broken.public_fields.categories[0].values.touchpoint_size_mm = "invalid";
            reject(JSON.stringify(broken), "invalid_public_value_rejected");
            broken.metadata.profile_type = "UnknownProfileType";
            reject(JSON.stringify(broken), "unknown_profile_type_rejected");
            phase = "after_rejection";
            const healthy = restore(text);
            verify(fixture.drop(healthy), "healthy_after_rejection");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"support_profile",phase:phase,status:fixture.lastStatus(),
                code:typeof error === "string" ? error : "qml_exception",line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
