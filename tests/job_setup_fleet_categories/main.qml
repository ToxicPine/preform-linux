import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models

Window {
    id: check
    width: 600
    height: 800
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    readonly property QtObject panel: QtObject {
        property var deviceCategories: check.categories
        property string fleetGroupLink: "https://dashboard.formlabs.com/#printers/group/morpfer-fixture"
    }
    readonly property QtObject receiver: QtObject {
        signal requestDashboardView(string url)
        onRequestDashboardView: url => check.requestedUrl = url
    }
    property var categories: []
    property var membership: ({})
    property var owner
    property var detachedId
    property Job.FleetDeviceCategoryModel retired
    property Job.FleetDeviceCategoryModel typedRow
    property string requestedUrl
    property string phase: "initial"
    Loader { id: view; width: parent.width }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_fleet_categories",
            code: typeof error === "string" ? error : "qml_exception", phase, factoryCode: factory.error, requestedUrl,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function texts(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        for (const child of item.children || []) texts(child, result);
    }
    function link(item) {
        if (typeof item.clicked === "function" && typeof item.tooltip === "string"
            && item.enabled && item.visible && item.acceptedButtons !== Qt.NoButton) {
            const labels = [];
            texts(item.parent, labels);
            if (labels.includes("Manage your printer group")
                && labels.every(value => value === "" || value === "Manage your printer group")) return item;
        }
        for (const child of item.children || []) {
            const candidate = link(child);
            if (candidate) return candidate;
        }
        return null;
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const expectedMaterials = {};
            for (const type of [13, 2, 0, 6]) {
                const machine = entries.find(value => value.name === type).machineType;
                const step = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
                verify(step && factory.error === "", "native_membership_printer");
                const printer = step.selectedPrinter;
                membership[printer.machineTypeIdString] = type === 0
                    ? [printer.serialNumber.value, printer.serialNumber.value] : [printer.serialNumber.value];
                const description = factory.deviceMaterialDescription(printer, printer.primaryMaterialCode);
                verify(factory.error === "", "native_primary_material_description");
                expectedMaterials[printer.machineTypeModel.getId().value] = description || "--";
            }
            membership["FORM-9-0"] = ["unsupported"];
            categories = factory.fleetCategories(Plugins.Manager.printersListProvider, membership);
            verify(factory.error === "" && categories.length === 4, "group_only_present_native_devices");
            verify(categories.map(row => row.machineTypeId.value).join("|") === "FORM-3-1|FORM-4-0|FRML-4-0|FUSX-1-0",
                "original_native_machine_order");
            verify(categories.map(row => row.deviceCount).join("|") === "1|2|1|1", "group_counts_preserve_membership");
            verify(categories.map(row => row.productName.value).join("|") === "Form 3|Form 4|Form 4L|Fuse X1",
                "native_product_name_gadgets");
            for (const row of categories) {
                verify(row.availableMaterials.length === 1
                    && row.availableMaterials[0] === expectedMaterials[row.machineTypeId.value],
                    "distinct_material_or_original_placeholder");
            }
            typedRow = categories[1];
            verify(typedRow && typedRow.deviceCount === 2, "original_typed_category");
            let rejected = false;
            try { typedRow.deviceCount = 77; } catch (_) { rejected = true; }
            verify(rejected && typedRow.deviceCount === 2, "category_fields_are_constant");
            const missing = factory.fleetCategories(Plugins.Manager.printersListProvider, {"FORM-4-0": ["missing"]});
            verify(missing.length === 0 && factory.error === "", "absent_devices_do_not_create_categories");
            factory.fleetCategories(Plugins.Manager.printersListProvider, {"FORM-4-0": [1]});
            verify(factory.error === "ExpectedFleetSerialString" && typedRow.deviceCount === 2,
                "invalid_serial_preserves_previous_snapshot");
            factory.fleetCategories(foreign, membership);
            verify(factory.error === "ExpectedPrinterListProvider", "foreign_provider_rejected");
            verify(factory.fleetCategories(Plugins.Manager.printersListProvider, {}).length === 0 && factory.error === "",
                "empty_membership_and_error_recovery");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "category_reads_preserve_active_project");
            phase = "original_panel";
            // Presentation fixture: actual category objects, test-owned link receiver.
            view.setSource("qrc:/qt/qml/UI/JobSetup/SidePanel/FleetDeviceInfoView.qml", {model: panel, controller: receiver});
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 150
        onTriggered: {
            try {
                verify(view.status === Loader.Ready && view.item && view.item.implicitHeight > 0,
                    "original_fleet_panel_loads");
                const labels = [];
                texts(view.item, labels);
                verify(labels.includes("Form 4") && labels.includes("Fuse X1") && labels.includes("2x")
                    && labels.includes("Manage your printer group"), "original_panel_renders_category_values");
                const manage = link(view.item);
                verify(manage, "original_dashboard_link");
                manage.clicked(null);
                verify(requestedUrl === panel.fleetGroupLink, "original_link_forwards_group_url");
                phase = "lifetime";
                owner = factoryComponent.createObject(check);
                const owned = owner.fleetCategories(Plugins.Manager.printersListProvider, membership);
                verify(owned.length === 4 && owner.error === "", "independent_category_snapshot");
                retired = owned[0];
                detachedId = retired.machineTypeId;
                owner.destroy();
                destroyed.start();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer destroyed: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(retired === null && detachedId.value === "FORM-3-1" && typedRow.deviceCount === 2,
                    "category_and_native_value_lifetimes");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
