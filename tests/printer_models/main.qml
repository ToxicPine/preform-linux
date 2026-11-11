import QtQml
import UI.ListModels 1.0 as Models
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    running: true
    interval: 1
    readonly property Models.FilteredPrintersListModel filtered: Models.FilteredPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        disableVirtualPrinters: false
        enableRemotePrinters: false
        filterByPresentMachineTypes: false
    }
    readonly property Models.JobSetupPrintersListModel setup: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: false
    }
    readonly property Models.PrintersNeedingUpdateModel updates: Models.PrintersNeedingUpdateModel {
        sourceModel: Plugins.Manager.printersListModel
    }
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            verify(filtered.sourceModel === Plugins.Manager.printersListModel
                && setup.sourceModel === filtered.sourceModel
                && updates.sourceModel === filtered.sourceModel, "native_source_model");
            verify(filtered.printers.length === filtered.count
                && setup.printers.length === setup.count
                && updates.printers.length === updates.count, "printer_count");
            const original = filtered.count;
            filtered.nameFilter = "preform-no-matching-printer-8e96fb5b";
            verify(filtered.count === 0 && filtered.printers.length === 0
                && !filtered.firstPrinter, "native_name_filter");
            filtered.nameFilter = "";
            verify(filtered.count === original, "native_filter_restore");
            filtered.allowOnlyConnectedPrinters = true;
            verify(filtered.count <= original && filtered.printers.length === filtered.count,
                "native_connection_filter");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "printer_models",
                code: typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
