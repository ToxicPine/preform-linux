import QtQuick
import QtQuick.Window
import Core.Scene 1.0 as Scene
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import Printer 1.0 as Printer
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models

Window {
    id: check
    width: 480
    height: 800
    visible: true
    color: "white"
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property QtObject step: QtObject {
        readonly property Job.PrinterTypeListModel filterablePrinterTypes: check.model
        readonly property bool isShowAllSelected: check.model && check.model.selectedRow.isShowAll === true
    }
    property Job.PrinterTypeListModel model
    property var retained
    property var owner
    property var baseline: []
    property var sourceTypes: []
    property int selectionChanges: 0
    property bool uiReady: false
    property int phase: 0
    property string activeId
    Rectangle { anchors.fill: parent; color: "white" }
    Loader {
        id: selector
        width: parent.width
        height: 48
        readonly property QtObject selectPrinterStep: check.step
        active: check.uiReady
        source: "qrc:/qt/qml/UI/JobSetup/JobSetupPrinterTypeSelector.qml"
    }
    Connections {
        target: check.model
        function onSelectedPrinterTypeNameChanged() { ++check.selectionChanges; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_printer_types",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error, phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function rows(model) {
        const result = [];
        for (let index = 0; index <= sourceTypes.length; ++index) {
            const row = model.getRow(index);
            if (Object.keys(row).length === 0) break;
            result.push(row);
        }
        return result;
    }
    function descendants(item, predicate) {
        let result = predicate(item) ? [item] : [];
        for (const child of item.children || []) result = result.concat(descendants(child, predicate));
        return result;
    }
    function identifier(machine) { return resolver.machineIdentifier(machine); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            verify(Printer.I_Printer.Ready===0 && Printer.I_Printer.NeedsConfirmation===1
                && Printer.I_Printer.NotReady===2,"native_print_readiness_enum");
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            sourceTypes = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            verify(factory.printerTypes(null, Plugins.Manager.machineTypes, 0) === null
                && factory.error === "ExpectedJobSetupPrintersListModel", "reject_missing_printer_count_source");
            model = factory.printerTypes(source, Plugins.Manager.machineTypes, 0);
            verify(model && factory.error === "", "typed_native_printer_type_model");
            baseline = rows(model);
            verify(baseline.length === sourceTypes.length && baseline[0].isShowAll && baseline[0].printerTypeName === 15,
                "show_all_precedes_native_printer_types");
            const physical = source.printers.filter(printer => !printer.isVirtual);
            verify(baseline[0].printerCount === physical.length, "native_total_excludes_virtual_printers");
            if (physical.length === 0) {
                verify(baseline.every(row => row.printerCount === 0)
                    && baseline.slice(1).map(row => row.printerTypeName).join(",")
                    === sourceTypes.filter(type => !type.isShowAll).map(type => type.name).join(","),
                    "zero_printer_group_preserves_native_order");
                verify(!baseline[0].hasDivider && baseline[1].hasDivider && baseline.slice(2).every(row => !row.hasDivider),
                    "native_zero_count_divider_placement");
            }
            const keys = ["name", "description", "machineType", "imageUrl", "learnMoreUrl", "selectedIconUrl", "normalIconUrl",
                "hiddenIconUrl", "isShowAll", "hasDivider", "printerTypeName", "printerCount"].sort();
            for (const row of baseline) {
                verify(Object.keys(row).sort().join(",") === keys.join(","), "original_twelve_printer_type_roles");
                const native = sourceTypes.find(type => type.name === row.printerTypeName);
                verify(native && native.productNameString === row.name && native.isShowAll === row.isShowAll,
                    "native_type_name_and_identity");
                verify(Number.isInteger(row.printerCount) && row.printerCount >= 0, "native_printer_count");
                verify(row.selectedIconUrl.toString().endsWith("/white.svg")
                    && row.normalIconUrl.toString().endsWith("/normal.svg")
                    && (row.hiddenIconUrl.toString().endsWith("/none.svg") || row.isShowAll), "native_icon_variants");
                if (!row.isShowAll) verify(JSON.stringify(identifier(row.machineType)) === JSON.stringify(identifier(native.machineType)),
                    "native_machine_capability_identity");
            }
            const form4 = baseline.find(row => row.printerTypeName === 0);
            const form4b = baseline.find(row => row.printerTypeName === 1);
            verify(form4.description === "SLA 3D Printer\n200 x 125 x 210 mm"
                && form4.imageUrl.toString() === "qrc:/lib/UI/icons/JobSetup/Form4.png"
                && form4.learnMoreUrl.toString() === "https://formlabs.com/3d-printers/form-4/", "original_resin_printer_presentation");
            verify(baseline.find(row => row.printerTypeName === 11).description === "SLS 3D Printer\n165 x 165 x 300 mm",
                "original_powder_printer_presentation");
            verify(identifier(form4.machineType).required_capabilities.length === 0
                && identifier(form4b.machineType).required_capabilities.length > 0, "distinct_biocompatible_variant");
            verify(model.getSelectionIndex() === baseline.findIndex(row => row.printerTypeName === 0)
                && model.selectedRow.name === form4.name && model.getSelectedRow().printerTypeName === 0, "native_initial_selection");
            verify(Object.keys(model.getRow(-1)).length === 0 && Object.keys(model.getRow(baseline.length)).length === 0,
                "invalid_row_returns_empty_map");
            model.selectedPrinterTypeName = 1;
            verify(model.selectedRow.name === form4b.name && selectionChanges === 1, "typed_printer_variant_selection");
            model.selectedPrinterTypeName = 1;
            verify(selectionChanges === 1, "repeat_selection_is_silent");
            const previous = model.selectedRow;
            verify(!factory.configurePrinterTypes(model, foreign, Plugins.Manager.machineTypes)
                && factory.error === "NativePrinterTypeDetailsFailed" && model.selectedRow.name === previous.name,
                "invalid_native_source_preserves_model");
            verify(factory.configurePrinterTypes(model, source, Plugins.Manager.machineTypes) && factory.error === ""
                && model.selectedPrinterTypeName === 1 && selectionChanges === 1, "refresh_preserves_selection_and_recovers_after_error");
            owner = ownerFactory.createObject(check);
            const owned = owner.printerTypes(source, Plugins.Manager.machineTypes, 1);
            retained = owned.getSelectedRow();
            owner.destroy();
            uiReady = true;
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 350
        onTriggered: {
            try {
                check.verify(selector.status === Loader.Ready && selector.item.currentIndex === check.model.getSelectionIndex(),
                    "original_printer_type_selector_loads_and_tracks_native_model");
                check.verify(check.retained.name === "Form 4B"
                    && check.identifier(check.retained.machineType).required_capabilities.length > 0,
                    "snapshot_retains_native_machine_after_owner_destruction");
                if (check.phase === 0) {
                    check.verify(check.model.selectedPrinterTypeName === 1, "dropdown_initialization_preserves_native_identity");
                    selector.item.currentIndex = 0;
                    check.verify(check.model.selectedPrinterTypeName === 1, "programmatic_index_does_not_commit_selection");
                    selector.item.refresh();
                    selector.item.currentIndex = check.baseline.findIndex(row => row.printerTypeName === 11);
                    selector.item.activated(selector.item.currentIndex);
                    check.verify(check.model.selectedPrinterTypeName === 11 && check.model.selectedRow.name === "Fuse 1",
                        "original_dropdown_changes_native_selection");
                    selector.item.down = true;
                    selector.item.popup.open();
                    check.phase = 1;
                    settle.start();
                } else if (check.phase === 1) {
                    const entries = check.descendants(selector.item.popup.contentItem, item => item.modelData !== undefined
                        && item.isDropDownTopItem !== undefined && item.isDropDownTopItem === false);
                    check.verify(entries.length > 0 && entries.every(item => item.modelData.name !== undefined),
                        "original_delegate_uses_list_model_roles");
                    selector.item.down = false;
                    selector.item.popup.close();
                    check.model.selectedPrinterTypeName = 1;
                    selector.item.refresh();
                    const supported = Plugins.Manager.qml_getMachineTypesSupportedByWorkspace(Scene.Workspace.Dental);
                    check.verify(check.factory.configurePrinterTypes(check.model, check.source, supported) && check.factory.error === "",
                        "workspace_machine_list_refresh");
                    check.verify(check.model.selectedPrinterTypeName === 1, "model_reset_preserves_native_selection");
                    selector.item.refresh();
                    const expected = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(supported);
                    check.verify(check.rows(check.model).length === expected.length
                        && check.rows(check.model).every(row => expected.some(type => type.name === row.printerTypeName)),
                        "native_workspace_type_filtering");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "printer_type_selection_preserves_active_scene");
                    const args = Qt.application.arguments;
                    const output = args.indexOf("--screenshot");
                    if (output >= 0) {
                        check.verify(output + 1 < args.length, "missing_screenshot_path");
                        selector.item.popup.open();
                        capture.start();
                    } else Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer {
        id: capture
        interval: 350
        onTriggered: {
            try {
                const args = Qt.application.arguments;
                check.verify(check.contentItem.grabToImage(result => {
                    try { check.verify(result.saveToFile(args[args.indexOf("--screenshot") + 1]), "screenshot_save"); Qt.exit(0); }
                    catch (error) { check.fail(error); }
                }), "screenshot_capture");
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
