import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models

Window {
    id: check
    width: 900
    height: 650
    visible: true
    color: "white"
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property QtObject foreign: QtObject {}
    readonly property Component sourceFactory: Component {
        Models.JobSetupPrintersListModel {
            sourceModel: Plugins.Manager.printersListModel
            enableVirtualPrinters: true
            enableRemotePrinters: true
        }
    }
    property var transientSource
    property Job.SelectPrinterStep step
    readonly property Job.BaseJobSetupStep baseStep: step
    property var machines: []
    property int sceneChanges: 0
    property int printerChanges: 0
    property int typeChanges: 0
    property string activeId
    property bool uiReady: false
    property bool verifyInterface: false
    readonly property int screenshotIndex: Qt.application.arguments.indexOf("--screenshot-url")
    Loader {
        id: view
        width: parent.width
        readonly property Job.SelectPrinterStep jobSetupStepModel: check.step
        active: check.uiReady && check.verifyInterface
        source: "qrc:/qt/qml/UI/JobSetup/JobSetupPrinterStep.qml"
    }
    Connections {
        target: check.step
        function onPrinterTypeForSceneChanged() { ++check.sceneChanges; }
        function onSelectedPrinterChanged() { ++check.printerChanges; }
        function onSelectedPrinterTypeChanged() { ++check.typeChanges; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_printer_step",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function machine(name) {
        return machines.find(type => type.name === name).machineType;
    }
    function id(machine) { return JSON.stringify(resolver.machineIdentifier(machine)); }
    function sceneId() { return id(factory.printerStepMachine(step)); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            machines = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            step = factory.printerStep(source, Plugins.Manager.machineTypes, machine(0), null, 0);
            verify(step && factory.error === "", "construct_native_printer_step");
            verify(baseStep === step, "typed_printer_step_inheritance");
            verify(step.shortTitle === "Printer" && step.title === "Choose Printer"
                && step.sectionComponentUrl.toString().endsWith("JobSetupPrinterStep.qml"), "original_step_presentation");
            verify(step.filterablePrinterTypes.selectedPrinterTypeName === 0 && !step.isShowAllSelected,
                "scene_machine_sets_initial_type");
            verify(step.selectedPrinter.isVirtual && id(step.selectedPrinter.machineTypeModel) === id(machine(0)),
                "native_virtual_printer_fallback");
            verify(step.supportedMachineTypes.length > 0 && Array.from(step.supportedMachineTypes).some(type => id(type) === id(machine(0))),
                "owning_native_machine_list_in_qml");
            const model = step.filterablePrinterTypes;
            step.qml_selectPrinterType(1);
            verify(step.selectedPrinter.isVirtual && id(step.selectedPrinter.machineTypeModel) === id(machine(1))
                && sceneId() === id(machine(1)) && sceneChanges === 1, "biocompatible_variant_changes_scene_and_virtual_printer");
            step.qml_selectPrinterType(1);
            verify(sceneChanges === 1 && printerChanges === 1 && typeChanges === 1, "repeat_selection_is_silent");
            source.rowCountChanged();
            verify(sceneChanges === 1 && printerChanges === 1 && typeChanges === 1
                && step.filterablePrinterTypes === model, "count_refresh_preserves_identity_and_selection");
            step.qml_selectPrinterType(15);
            verify(step.isShowAllSelected && sceneId() === id(machine(1)) && sceneChanges === 1
                && printerChanges === 1 && step.supportedMachineTypes.length === 1
                && id(step.supportedMachineTypes[0]) === sceneId(), "show_all_preserves_scene_and_printer");
            const otherVirtual = source.printers.find(printer => printer.isVirtual && id(printer.machineTypeModel) === id(machine(11)));
            step.selectedPrinter = otherVirtual;
            verify(sceneId() === id(machine(1)) && printerChanges === 1, "show_all_rejects_unrelated_virtual_printer");
            step.selectedPrinter = null;
            verify(printerChanges === 1, "null_selection_is_ignored");
            step.qml_updateNameFilterInPrinterListModel("no-printer-matches-this-query");
            step.qml_selectPrinterType(11);
            verify(sceneId() === id(machine(11)) && id(step.selectedPrinter.machineTypeModel) === id(machine(11)),
                "search_cannot_hide_virtual_fallback");
            step.qml_updateNameFilterInPrinterListModel("");
            const selectedBeforeSceneRequest = step.selectedPrinter;
            step.requestNewMachineTypeForScene(machine(0));
            verify(sceneId() === id(machine(0)) && step.filterablePrinterTypes.selectedPrinterTypeName === 11
                && step.selectedPrinter === selectedBeforeSceneRequest, "scene_request_does_not_change_filter_or_printer");
            const before = sceneId();
            verify(!factory.configurePrinterStep(step, foreign, Plugins.Manager.machineTypes, machine(0), null, 0)
                && factory.error === "ExpectedJobSetupPrintersListModel" && sceneId() === before,
                "invalid_source_preserves_step");
            verify(factory.configurePrinterStep(step, source, Plugins.Manager.machineTypes, machine(0), null, 2)
                && factory.error === "" && step.stepNumber === 2 && step.filterablePrinterTypes === model,
                "refresh_preserves_constant_model_identity");
            verify(!factory.configurePrinterStep(step, source, Plugins.Manager.machineTypes, machine(0), foreign, 0)
                && factory.error === "ExpectedNativePrinter" && sceneId() === id(machine(0)),
                "invalid_printer_preserves_step");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "step_selection_preserves_active_project");
            transientSource = sourceFactory.createObject(check);
            verify(factory.configurePrinterStep(step, transientSource, Plugins.Manager.machineTypes, machine(0), null, 2),
                "configure_transient_source");
            transientSource.destroy();
            uiReady = true;
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 500
        onTriggered: {
            try {
                if (check.verifyInterface) check.verify(view.status === Loader.Ready, "original_printer_step_loads");
                check.verify(check.transientSource === null, "count_source_destroyed");
                check.step.qml_selectPrinterType(11);
                check.verify(check.sceneId() === check.id(check.machine(11)) && check.step.selectedPrinter.isVirtual,
                    "selection_survives_count_source_destruction");
                if (check.verifyInterface && check.screenshotIndex >= 0) {
                    check.verify(check.contentItem.grabToImage(result => {
                        if (!result.saveToFile(Qt.application.arguments[check.screenshotIndex + 1]))
                            check.fail("screenshot_write");
                        else Qt.exit(0);
                    }), "screenshot_capture");
                } else Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
