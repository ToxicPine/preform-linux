import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job

QtObject {
    id: check
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property QtObject foreign: QtObject {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    property Job.MaterialVersionModel version
    property Job.MaterialVersionModel ownedVersion
    property var labels: ({})
    property string activeId: ""
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_material_version",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            labels: labels, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            let machine = null;
            for (const candidate of Plugins.Manager.machineTypes) {
                const identifier = resolver.machineIdentifier(candidate);
                if (identifier.machine_type_id === "FORM-4-0" && identifier.required_capabilities.length === 0)
                    machine = candidate;
            }
            verify(machine, "native_material_version_machine");
            const candidates = resolver.availableProfiles(machine).filter(value => value.source === 0);
            const expected = {"05": "V5", "21": "V2.1", "11": "V1.1"};
            const seen = new Set();
            for (const candidate of candidates) {
                const suffix = candidate.versionedMaterialCode.slice(-2);
                if (!expected[suffix] || seen.has(suffix)) continue;
                const source = Settings.Registry.qml_findPrintSetting(candidate.id);
                version = factory.materialVersion(source);
                verify(version && version instanceof Job.MaterialVersionModel && factory.error === "",
                    "typed_material_version");
                labels[source.versionedMaterialCode] = version.versionString;
                verify(version.versionString === expected[suffix], "native_material_version_label");
                let readonlyRejected = false;
                try { version.versionString = "incorrect"; } catch (_) { readonlyRejected = true; }
                verify(readonlyRejected && version.versionString === expected[suffix], "immutable_material_version");
                verify(source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "material_version_preserves_source");
                const owner = ownerFactory.createObject(check);
                ownedVersion = owner.materialVersion(source);
                verify(ownedVersion && ownedVersion.versionString === expected[suffix], "owned_material_version");
                if (suffix === "05") {
                    const custom = source.qml_copyAndMakeCustom();
                    custom.name = "Material version λ";
                    verify(factory.materialVersion(custom).versionString === expected[suffix], "custom_profile_material_version");
                }
                owner.destroy();
                seen.add(suffix);
            }
            verify(seen.size === 3, "major_and_minor_native_material_versions");
            const legacy = resolver.resolve({machine_type_id: "FORM-3-1", required_capabilities: [],
                versioned_material_code: "FLGPBK41", layer_thickness_mm: 0.1});
            verify(legacy && factory.materialVersion(legacy).versionString === "V4.1",
                "legacy_native_minor_material_version");
            verify(factory.materialVersion(null) === null && factory.error === "ExpectedNativePrintSetting",
                "reject_null_material_version_source");
            verify(factory.materialVersion(foreign) === null && factory.error === "ExpectedNativePrintSetting",
                "reject_foreign_material_version_source");
            const source = Settings.Registry.qml_findPrintSetting(candidates[0].id);
            verify(factory.materialVersion(source) !== null && factory.error === "", "material_version_error_recovery");
            cleanup.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer cleanup: Timer {
        interval: 100
        onTriggered: {
            try {
                check.verify(check.ownedVersion === null, "material_version_owner_cleanup");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "material_version_preserves_active_scene");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
