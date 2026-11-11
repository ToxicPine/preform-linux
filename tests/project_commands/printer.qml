import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.ListModels 1.0 as Models

Timer {
    interval: 1
    running: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Models.JobSetupPrintersListModel source: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    readonly property var commands: Native.ProjectCommands
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property string phase: "initial"
    function verify(ok, code) { if (!ok) throw code; }
    onTriggered: {
        try {
            const machines = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes);
            const machine = machines.find(value => value.name === 0).machineType;
            const selection = factory.printerStep(source, Plugins.Manager.machineTypes, machine, null, 0);
            const profile = resolver.resolve({machine_type_id:"FORM-4-0", required_capabilities:[],
                versioned_material_code:"FLGPBK05", layer_thickness_mm:0.1});
            verify(selection && selection.selectedPrinter && profile && factory.error === "", "native_inputs");
            const previous = info.activePrintSetting;
            phase = "manual";
            commands.changeActivePrintSettingWithManualPrinterSelection(profile, selection.selectedPrinter);
            verify(info.activePrintSetting.qml_equalTo(profile) && history.canUndo, "manual_profile_applied");
            verify(info.activePrinter && info.activePrinter.machineTypeModel === selection.selectedPrinter.machineTypeModel,
                "manual_printer_applied");
            history.undo();
            verify(info.activePrintSetting.qml_equalTo(previous), "manual_profile_undo");
            history.redo();
            verify(info.activePrintSetting.qml_equalTo(profile), "manual_profile_redo");
            phase = "auto";
            const changed = profile.qml_copyAndMakeCustom();
            changed.name = "Command profile λ";
            commands.changeActivePrintSettingWithAutoPrinterSelection(changed);
            verify(info.activePrintSetting.qml_equalTo(changed), "auto_profile_applied");
            changed.name = "Detached mutation";
            verify(info.activePrintSetting.name === "Command profile λ", "profile_is_owned_snapshot");
            history.undo();
            verify(info.activePrintSetting.qml_equalTo(profile), "auto_profile_undo");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure", case:"project_commands_printer", phase,
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
