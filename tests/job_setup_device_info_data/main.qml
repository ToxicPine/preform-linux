import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.ListModels 1.0 as Models

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property QtObject foreign: QtObject {}
    property int printerType: -1
    property string actualName
    property string machineId
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_device_info_data",
            code: typeof error === "string" ? error : "qml_exception", printerType, actualName, machineId,
            factoryCode: factory.error, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const provider = Plugins.Manager.printersListProvider;
            factory.deviceInfoData(null, null);
            verify(factory.error === "ExpectedPrinterListProvider", "null_provider_rejected");
            let previous;
            // B selectors share generic virtual hardware with their base model.
            // Information labels describe that hardware, not the selector category.
            for (const fixture of [[0, "FORM-4-0", "Form 4"], [1, "FORM-4-0", "Form 4"],
                [2, "FRML-4-0", "Form 4L"], [6, "FORM-3-1", "Form 3"],
                [11, "PILK-1-0", "Fuse 1"], [13, "FUSX-1-0", "Fuse X1"]]) {
                printerType = fixture[0];
                const machine = entries.find(value => value.name === printerType).machineType;
                const step = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
                verify(step && step.selectedPrinter.isVirtual && factory.error === "", "native_virtual_printer");
                const data = factory.deviceInfoData(provider, step.selectedPrinter);
                machineId = step.selectedPrinter.machineTypeIdString;
                actualName = data.productName ? data.productName.value : "";
                verify(factory.error === "" && data.productName && typeof data.productName.value === "string",
                    "native_product_name_value");
                verify(machineId === fixture[1] && data.productName.value === fixture[2],
                    "native_product_name_matches_machine_id");
                verify(typeof data.rawFirmwareVersion === "string", "native_firmware_display_string");
                verify(data.hasGroup === false && data.groupName === undefined
                    && data.groupId === undefined && data.cloudQueueId === undefined, "no_parent_queue_is_absent");
                const repeated = factory.deviceInfoData(provider, step.selectedPrinter);
                verify(repeated.productName.value === data.productName.value
                    && repeated.rawFirmwareVersion === data.rawFirmwareVersion, "stable_native_snapshots");
                if (previous) verify(previous.productName.value.length > 0, "older_native_value_remains_owned");
                previous = data;
            }
            factory.deviceInfoData(provider, foreign);
            verify(factory.error === "NativePrinterRetentionFailed", "foreign_printer_rejected");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "information_reads_preserve_project");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
