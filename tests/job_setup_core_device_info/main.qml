import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models

Window {
    id: check
    width: 480
    height: 720
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject receiver: QtObject {
        property var printer: check.printer
        signal requestDashboardView(string url)
        signal requestUpdatePrinter()
        signal requestDownloadLogs()
        signal requestDownloadHistory()
        signal requestUploadDiagnosticPrint()
    }
    property Job.CoreDeviceInfoModel model
    readonly property Job.I_DeviceInfoModel interfaceModel: model
    property var printer
    property var owner
    property var detachedName
    property int notifications: 0
    property int nativeNotifications: 0
    property int printerType: -1
    property string phase: "initial"
    property string activeId
    Loader { id: view; width: parent.width }
    Connections { target: check.model; function onDataChanged() { ++check.notifications; } }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_core_device_info",
            code: typeof error === "string" ? error : "qml_exception", phase, printerType,
            factoryCode: factory.error, notifications, nativeNotifications,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function texts(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        for (const child of item.children || []) texts(child, result);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            factory.coreDeviceInfo(null, null);
            verify(factory.error === "ExpectedPrinterListProvider", "invalid_provider_rejected");
            for (const type of [0, 1, 2, 6, 11, 13]) {
                printerType = type;
                const machine = entries.find(value => value.name === type).machineType;
                const step = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
                verify(step && factory.error === "", "native_printer_step");
                printer = step.selectedPrinter;
                model = factory.coreDeviceInfo(Plugins.Manager.printersListProvider, printer);
                verify(model && interfaceModel === model && factory.error === "", "typed_device_information");
                verify(model.visible && model.title === "Printer Details"
                    && model.sectionComponentUrl.toString() === "qrc:/qt/qml/UI/JobSetup/SidePanel/CoreDeviceInfoView.qml",
                    "original_information_section");
                const nativeData = factory.deviceInfoData(Plugins.Manager.printersListProvider, printer);
                verify(model.productName.value === nativeData.productName.value, "native_typed_product_name");
                verify(model.showRemotePrintStatus === printer.canBeRemotePrintEnabled
                    && model.showCameraStatus === factory.cameraPolicy(printer.machineTypeModel).snapshot_mode,
                    "native_status_visibility");
                verify(model.remotePrintStatus === "--" && model.cameraStatus === "--" && model.firmwareVersion === "--",
                    "virtual_printer_placeholders");
                verify(model.fleetGroupName === "None" && model.fleetGroupLink === "", "absent_group_presentation");
                verify(model.firmwareUpdateButtonText === (printer.isFirmwareBuildNumLowerThanPreform ? "Update Required" : "Update Firmware"),
                    "native_firmware_button_text");
                const icon = printer.isFirmwareBuildNumLowerThanPreform ? "qrc:/lib/UI/icons/update-available"
                    : printer.canAcceptFirmwareUpdateNow && !printer.isRemote ? "qrc:/icons/buttons/update_firmware"
                    : "qrc:/icons/buttons/update_firmware_disabled";
                verify(model.firmwareUpdateButtonIcon === icon, "native_firmware_button_icon");
                const tooltip = !printer.isConnected
                    ? "Updating firmware not supported for disconnected devices, please connect via USB or local network."
                    : printer.isRemote
                    ? "Updating firmware not supported for remote devices, please connect via USB or local network."
                    : !printer.canAcceptFirmwareUpdateNow
                    ? "Updating firmware not currently available for this device." : "Update Firmware";
                verify(model.firmwareUpdateButtonTooltip === tooltip, "native_firmware_button_tooltip");
                const before = notifications;
                const product = model.productName;
                nativeNotifications = 0;
                const onState = () => ++nativeNotifications;
                printer.stateChanged.connect(onState);
                printer.stateChanged();
                printer.stateChanged.disconnect(onState);
                verify(nativeNotifications > 0 && notifications === before + nativeNotifications
                    && model.productName.value === product.value,
                    "native_state_signal_refreshes_information");
            }
            phase = "original_panel";
            view.setSource(model.sectionComponentUrl, {model: model, controller: receiver});
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 150
        onTriggered: {
            try {
                verify(view.status === Loader.Ready && view.item && view.item.implicitHeight > 0,
                    "original_information_panel_loads");
                const labels = [];
                texts(view.item, labels);
                verify(labels.includes("Firmware") && labels.includes("--") && labels.includes(model.firmwareUpdateButtonText),
                    "original_information_panel_renders_values");
                phase = "lifetime";
                owner = factoryComponent.createObject(check);
                const owned = owner.coreDeviceInfo(Plugins.Manager.printersListProvider, printer);
                verify(owned && owner.error === "", "owned_information_model");
                detachedName = owned.productName;
                owner.destroy();
                destroyed.start();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer destroyed: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(detachedName.value === model.productName.value, "native_name_snapshot_survives_owner");
                printer.stateChanged();
                verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "information_preserves_active_project");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
