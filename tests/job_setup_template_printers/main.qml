import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job
import NativeTemplatePrintersFixture 1.0 as Fixtures

Window {
    id: check
    width: 1100
    height: 250
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Fixtures.TemplatePrintersFixture fixture: Fixtures.TemplatePrintersFixture {}
    property Job.PrinterTypeListModel model
    property var values: []
    property var baseline
    property int changes: 0
    property string phase: "initial"
    Row {
        Repeater {
            model: check.model
            Rectangle {
                width: 200
                height: 100
                required property string name
                required property var machineType
                required property bool hasDivider
                required property int printerCount
                Text { text: parent.name }
            }
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_template_printers",phase,
            code:typeof error === "string" ? error : "qml_exception",factoryCode:factory.error,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            baseline = JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            model = factory.dentalPrinterTypes();
            verify(model && factory.error === "", "fixed_dental_catalog_created");
            const args = Qt.application.arguments;
            verify(fixture.save(model,args[args.indexOf("--test-root") + 1] + "contract.json"),"original_contract_saved");
            verify(fixture.check(model),"qt_base_chain_and_item_model_contract");
            verify(model.selectedPrinterTypeName === 6 && model.getSelectionIndex() === -1
                && Object.keys(model.selectedRow).length === 0,"upstream_unselected_constructor_default");
            const expected = [[1,"Form 4B","FORM-4-0"],[3,"Form 4BL","FRML-4-0"],
                [7,"Form 3B/3B+","FRMB-3-0"],[9,"Form 3BL","FRBL-3-0"],[10,"Form 2","FORM-2-0"]];
            const sources = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(
                Plugins.Manager.qml_getMachineTypesSupportedByWorkspace(1)).filter(type => !type.isShowAll);
            verify(sources.length === expected.length,"native_dental_workspace_catalog");
            for (let index=0;index<expected.length;++index) {
                const row = model.getRow(index);
                values.push(row);
                verify(row.printerTypeName === expected[index][0] && row.name === expected[index][1]
                    && row.machineType.getId().value === expected[index][2],"original_fixed_printer_order");
                verify(row.printerTypeName === sources[index].name && row.name === sources[index].productNameString
                    && !row.isShowAll && !row.hasDivider && row.printerCount === 0,"fixed_rows_preserve_native_identity_without_dynamic_count_groups");
                verify(row.imageUrl.toString().startsWith("qrc:") && row.learnMoreUrl.toString().startsWith("https:")
                    && row.selectedIconUrl.toString().startsWith("qrc:") && row.normalIconUrl.toString().startsWith("qrc:")
                    && row.hiddenIconUrl.toString().startsWith("qrc:") && row.description.includes("mm"),"native_printer_presentation_assets");
            }
            verify(Object.keys(model.getRow(-1)).length === 0 && Object.keys(model.getRow(5)).length === 0,"out_of_range_rows_are_empty_maps");
            model.selectedPrinterTypeNameChanged.connect(() => ++changes);
            model.selectedPrinterTypeName = 1;
            verify(changes === 1 && model.getSelectionIndex() === 0 && model.selectedRow.name === "Form 4B",
                "inherited_item_model_exposes_working_native_enum_selection");
            model.selectedPrinterTypeName = 1;
            verify(changes === 1,"unchanged_selection_is_silent");
            model.selectedPrinterTypeName = 10;
            verify(changes === 2 && model.getSelectionIndex() === 4 && model.getSelectedRow().name === "Form 2"
                && values[0].name === "Form 4B","retained_row_maps_are_independent_snapshots");
            phase = "delegates";
            finish.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id: finish
        interval: 300
        onTriggered: {
            try {
                verify(check.contentItem.children[0].children.filter(item => item.name !== undefined).length === 5,
                    "qt_repeater_renders_fixed_list_roles");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "fixed_catalog_leaves_active_project_unchanged");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
