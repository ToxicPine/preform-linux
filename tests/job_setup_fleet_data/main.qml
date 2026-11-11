import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import UI.ListModels 1.0 as Models

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property QtObject foreign: QtObject {}
    property int printerType: -1
    property string machineId
    property string serial
    property string materialCode
    property string phase: "initial"
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_fleet_data",
            code: typeof error === "string" ? error : "qml_exception", phase, printerType,
            machineId, serial, materialCode, factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const provider = Plugins.Manager.printersListProvider;
            let previous;
            for (const type of [0, 2, 6, 11, 13]) {
                phase = "member";
                printerType = type;
                const machine = entries.find(value => value.name === type).machineType;
                const step = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
                verify(step && factory.error === "", "native_virtual_printer");
                const printer = step.selectedPrinter;
                machineId = printer.machineTypeIdString;
                serial = printer.serialNumber.value;
                const row = factory.fleetMemberData(provider, machineId, serial);
                verify(factory.error === "" && row.machine && row.machineTypeId && row.productName,
                    "native_printer_id_lookup_and_member_values");
                verify(row.machineTypeId.value === row.machine.getId().value
                    && JSON.stringify(resolver.machineIdentifier(row.machine))
                    === JSON.stringify(resolver.machineIdentifier(printer.machineTypeModel)), "member_uses_actual_machine_model");
                verify(row.machineKey.startsWith(row.machineTypeId.value)
                    && row.productName.value === factory.deviceInfoData(provider, printer).productName.value,
                    "native_machine_group_key_and_product");
                if (previous) verify(previous.machine.getId().value === previous.machineTypeId.value,
                    "previous_machine_snapshot_remains_owned");
                previous = row;
                phase = "material";
                const candidates = resolver.availableProfiles(printer.machineTypeModel).filter(value => value.source === 0);
                const versions = new Set();
                for (const candidate of candidates) {
                    const suffix = candidate.versionedMaterialCode.slice(-2);
                    if (versions.has(suffix)) continue;
                    materialCode = candidate.versionedMaterialCode;
                    const profile = Settings.Registry.qml_findPrintSetting(candidate.id);
                    const description = factory.deviceMaterialDescription(printer, materialCode);
                    verify(factory.error === "" && description === profile.materialNameWithVersion,
                        "device_material_matches_native_profile_display_name");
                    versions.add(suffix);
                    if (versions.size === 3) break;
                }
                verify(versions.size > 0, "native_material_samples");
                verify(factory.deviceMaterialDescription(printer, "") === "" && factory.error === "",
                    "empty_primary_material_has_no_name");
                verify(factory.deviceMaterialDescription(printer, "ZZZZZZ01") === "" && factory.error === "",
                    "unknown_base_material_has_no_name");
                const description = factory.deviceMaterialDescription(printer, printer.primaryMaterialCode);
                verify(factory.error === "" && (description === "" ? row.material === undefined : row.material === description),
                    "member_material_uses_native_primary_code");
            }
            phase = "missing";
            verify(Object.keys(factory.fleetMemberData(provider, machineId, "morpfer-no-such-device")).length === 0
                && factory.error === "", "missing_member_is_absent");
            verify(Object.keys(factory.fleetMemberData(provider, "FORM-9-0", serial)).length === 0
                && factory.error === "", "unsupported_machine_family_is_absent");
            factory.fleetMemberData(foreign, machineId, serial);
            verify(factory.error === "NativePrinterLookupFailed", "foreign_provider_rejected");
            factory.deviceMaterialDescription(foreign, "FLGPBK05");
            verify(factory.error === "NativeDeviceMaterialDescriptionFailed", "foreign_printer_rejected");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "fleet_reads_preserve_active_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
