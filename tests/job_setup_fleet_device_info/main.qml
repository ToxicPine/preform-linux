import QtQuick
import QtQuick.Window
import NativeQueueFixture 1.0 as Fixture
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import MaterialRegistry 1.0 as Materials
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models

Window {
    id: check
    width: 600
    height: 800
    visible: true
    readonly property Fixture.QueueFixture fixture: Fixture.QueueFixture {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property Component controllerComponent: Component { Job.JobSetupController {} }
    readonly property QtObject receiver: QtObject {
        signal requestDashboardView(string url)
        onRequestDashboardView: url => check.requestedUrl = url
    }
    property var owner
    property var controllerOwner
    property QtObject queue
    property Job.FleetDeviceInfoModel model
    readonly property Job.I_DeviceInfoModel interfaceModel: model
    property Job.CoreDeviceInfoModel childModel
    property Job.FleetDeviceCategoryModel retired
    property var detachedId
    property var detachedName
    property var printer
    property var printers: []
    property var state
    property string requestedUrl
    property string activeId
    property string phase: "initial"
    property int notifications: 0
    property int nativeNotifications: 0
    Loader { id: view; width: parent.width }
    Connections { target: check.model; function onDataChanged() { ++check.notifications; } }
    Connections { target: check.queue; function onStateChanged() { ++check.nativeNotifications; } }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_fleet_device_info",
            code: typeof error === "string" ? error : "qml_exception", phase,
            fixtureCode: fixture.error, factoryCode: factory.error, ownerCode: owner ? owner.error : null,
            sceneMachine: Native.ProjectInfo.activeKnobs.material_Scene.identifier_machineTypeId,
            printerMachine: printer ? printer.machineTypeIdString : null,
            controllerMachine: controllerOwner ? resolver.machineIdentifier(controllerOwner.machineTypeForScene) : null,
            selectedMachine: controllerOwner && controllerOwner.printer ? controllerOwner.printer.machineTypeIdString : null,
            notifications, nativeNotifications,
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
    function update(membership) {
        const before = notifications;
        const sourceBefore = nativeNotifications;
        state = Object.assign({}, state, {canonical_machine_type_ids: membership});
        verify(fixture.update(state) && fixture.error === "", "native_update_succeeds");
        verify(notifications - before === nativeNotifications - sourceBefore,
            "model_follows_each_native_state_notification");
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const entries = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            for (const type of [0, 2, 6]) {
                const machine = entries.find(value => value.name === type).machineType;
                const step = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
                verify(step && factory.error === "", "seed_native_printer");
                printers.push(step.selectedPrinter);
            }
            printer = printers[0];
            const membership = {};
            membership[printer.machineTypeIdString] = [printer.serialNumber.value];
            state = {name: "Morpfer-Fleet", canonical_machine_type_ids: membership,
                supported_canonical_machine_type_ids: printers.map(value => value.machineTypeIdString),
                has_form_auto: false, group: "morpfer-group", id: "morpfer-queue",
                queue_paused: false, cloud_slicing_disabled: false};
            queue = fixture.create(Plugins.Manager.printersListProvider, "Morpfer-Fleet", state);
            verify(queue && queue.isCloudQueue && fixture.error === "", "real_native_queue_created");
            const queueStep = factory.printerStep(source, Plugins.Manager.machineTypes,
                printer.machineTypeModel, queue, 0);
            verify(queueStep && factory.error === "" && queueStep.selectedPrinter === queue,
                "queue_input_keeps_physical_scene_machine");
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            owner = factoryComponent.createObject(check);
            owner.fleetDeviceInfo(Plugins.Manager.printersListProvider, printer);
            verify(owner.error === "ExpectedCloudQueue", "individual_printer_rejected");
            model = owner.fleetDeviceInfo(Plugins.Manager.printersListProvider, queue);
            verify(model && owner.error === "" && interfaceModel === model, "typed_live_fleet_model");
            verify(model.visible && model.title === "Printer Group Details"
                && model.sectionComponentUrl.toString() === "qrc:/qt/qml/UI/JobSetup/SidePanel/FleetDeviceInfoView.qml",
                "original_fleet_section_contract");
            verify(model.fleetGroupLink === "https://dashboard.formlabs.com/#printers/group/morpfer-group",
                "native_group_link");
            const rows = model.deviceCategories;
            verify(rows.length === 1 && rows[0].deviceCount === 1 && rows[0].productName.value === "Form 4",
                "native_public_membership_decoded");
            retired = rows[0];
            detachedId = retired.machineTypeId;
            detachedName = retired.productName;
            verify(model.deviceCategories[0] !== retired, "fresh_constant_rows_per_read");
            childModel = factory.coreDeviceInfo(Plugins.Manager.printersListProvider, printer);
            verify(childModel && factory.error === "" && childModel.fleetGroupName === "Morpfer-Fleet"
                && childModel.fleetGroupLink === model.fleetGroupLink, "native_child_parent_group");
            const scene = Native.ProjectInfo.activeKnobs.material_Scene;
            controllerOwner = controllerComponent.createObject(check, {
                pluginManager: Plugins.Manager, printSettingsRegistry: Settings.Registry,
                materialRegistry: Materials.Registry, printerListProvider: Plugins.Manager.printersListProvider,
                printerListModelForPrinterTypeSelector: source, printer: Native.ProjectInfo.activePrinter,
                materialSceneKnobs: scene
            });
            verify(controllerOwner && controllerOwner.isConfirmButtonEnabled, "controller_initialized_from_project");
            controllerOwner.printer = queue;
            verify(controllerOwner && controllerOwner.printer === queue
                && controllerOwner.deviceInfoModel.title === "Printer Group Details"
                && controllerOwner.isConfirmButtonEnabled && !controllerOwner.showCameraFeedDropdown,
                "controller_selects_live_fleet_information");
            const coreSelection = factory.printerStep(source, Plugins.Manager.machineTypes,
                controllerOwner.machineTypeForScene, null, 0);
            verify(coreSelection && factory.error === "", "core_printer_for_current_controller_machine");
            controllerOwner.printer = coreSelection.selectedPrinter;
            verify(controllerOwner.printer === coreSelection.selectedPrinter
                && controllerOwner.deviceInfoModel.title === "Printer Details", "controller_switches_fleet_to_core");
            controllerOwner.printer = null;
            verify(controllerOwner.deviceInfoModel.title === "Printer Details", "controller_null_assignment_keeps_core");
            const emptyController = controllerComponent.createObject(check);
            verify(!emptyController.deviceInfoModel.visible, "controller_without_inputs_selects_empty");
            emptyController.destroy();
            controllerOwner.stepList[0].qml_selectPrinterType(15);
            controllerOwner.printer = queue;
            verify(controllerOwner.printer === queue && controllerOwner.isConfirmButtonEnabled
                && controllerOwner.deviceInfoModel.title === "Printer Group Details"
                && resolver.machineIdentifier(controllerOwner.machineTypeForScene).machine_type_id === printer.machineTypeIdString,
                "show_all_selects_physical_machine_present_in_queue");
            controllerOwner.stepList[0].qml_selectPrinterType(15);
            verify(controllerOwner.printer === queue
                && resolver.machineIdentifier(controllerOwner.machineTypeForScene).machine_type_id === printer.machineTypeIdString,
                "show_all_preserves_compatible_queue_and_scene");
            controllerOwner.stepList[0].qml_selectPrinterType(0);
            verify(controllerOwner.printer === queue && controllerOwner.isConfirmButtonEnabled,
                "compatible_physical_type_keeps_selected_queue");
            controllerOwner.stepList[0].qml_selectPrinterType(2);
            verify(controllerOwner.printer !== queue && controllerOwner.deviceInfoModel.title === "Printer Details",
                "absent_physical_type_selects_core_fallback");
            controllerOwner.printer = queue;
            verify(controllerOwner.printer === queue && controllerOwner.isConfirmButtonEnabled
                && controllerOwner.deviceInfoModel.title === "Printer Group Details",
                "repeated_queue_input_reaches_changed_working_selection");
            controllerOwner.stepList[0].qml_selectPrinterType(15);
            controllerOwner.printer = queue;
            verify(resolver.machineIdentifier(controllerOwner.machineTypeForScene).machine_type_id === printer.machineTypeIdString,
                "repeated_queue_input_rechecks_present_machines");
            update({});
            controllerOwner.stepList[0].qml_selectPrinterType(15);
            controllerOwner.printer = queue;
            verify(controllerOwner.printer === queue && controllerOwner.isConfirmButtonEnabled
                && controllerOwner.stepList[0].isShowAllSelected
                && resolver.machineIdentifier(controllerOwner.machineTypeForScene).machine_type_id === printer.machineTypeIdString,
                "empty_queue_keeps_physical_scene_in_show_all");
            update(membership);
            controllerOwner.destroy();
            phase = "original_panel";
            view.setSource(model.sectionComponentUrl, {model, controller: receiver});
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
                verify(labels.includes("Form 4") && labels.includes("1x")
                    && labels.includes("Manage your printer group"), "original_panel_renders_native_model");
                const manage = link(view.item);
                verify(manage, "original_dashboard_link");
                manage.clicked(null);
                verify(requestedUrl === model.fleetGroupLink, "original_link_forwards_native_group");
                phase = "live_updates";
                const duplicate = {};
                duplicate[printer.machineTypeIdString] = [printer.serialNumber.value, printer.serialNumber.value];
                update(duplicate);
                verify(nativeNotifications > 0 && model.deviceCategories[0].deviceCount === 2
                    && retired.deviceCount === 1, "updated_counts_and_immutable_retired_row");
                panelUpdated.start();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer panelUpdated: Timer {
        interval: 150
        onTriggered: {
            try {
                const labels = [];
                texts(view.item, labels);
                verify(labels.includes("2x"), "original_panel_observes_native_updates");
                update({});
                verify(model.deviceCategories.length === 0 && model.visible, "empty_membership_keeps_fleet_section");
                verify(childModel.fleetGroupName === "Morpfer-Fleet", "child_snapshot_waits_for_own_signal");
                printer.stateChanged();
                verify(childModel.fleetGroupName === "None" && childModel.fleetGroupLink === "",
                    "child_refresh_observes_removed_membership");
                const all = {};
                for (const value of printers) all[value.machineTypeIdString] = [value.serialNumber.value];
                update(all);
                const rows = model.deviceCategories;
                verify(rows.length === 3
                    && rows.map(row => row.machineTypeId.value).join("|") === "FORM-3-1|FORM-4-0|FRML-4-0"
                    && rows.every(row => row.deviceCount === 1), "native_machine_order_after_update");
                printer.stateChanged();
                verify(childModel.fleetGroupName === "Morpfer-Fleet", "child_group_restored");
                update(all);
                verify(model.deviceCategories.length === 3 && retired.deviceCount === 1,
                    "unchanged_update_preserves_captured_values");
                state = Object.assign({}, state, {group: "morpfer-updated-group"});
                update(all);
                verify(model.fleetGroupLink === "https://dashboard.formlabs.com/#printers/group/morpfer-updated-group",
                    "constant_link_getter_reads_current_native_group");
                printer.stateChanged();
                verify(childModel.fleetGroupLink === model.fleetGroupLink,
                    "child_link_refreshed_with_native_group");
                verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId,
                    "fleet_reads_and_updates_preserve_active_project");
                phase = "lifetime";
                verify(controllerOwner === null, "controller_and_its_retained_queue_models_released");
                view.source = "";
                verify(fixture.remove() && fixture.error === "" && queue,
                    "model_retains_queue_after_provider_removal");
                verify(model.deviceCategories.length === 3, "captured_rows_survive_provider_removal");
                owner.destroy();
                destroyed.start();
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer destroyed: Timer {
        interval: 75
        onTriggered: {
            try {
                verify(model === null && retired === null && queue === null,
                    "model_rows_and_native_queue_released");
                verify(detachedId.value === "FORM-4-0" && detachedName.value === "Form 4",
                    "detached_native_values_remain_valid");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
