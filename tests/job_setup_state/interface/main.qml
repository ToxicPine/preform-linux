import QtQuick
import QtQuick.Window
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import Task 1.0 as Task
import UI.JobSetup 1.0 as Job
import UI.ListModels 1.0 as Models
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1300
    height: 1000
    visible: true
    color: "white"
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    readonly property Models.JobSetupPrintersListModel printers: Models.JobSetupPrintersListModel {
        sourceModel: Plugins.Manager.printersListModel
        enableVirtualPrinters: true
        enableRemotePrinters: true
    }
    property var state
    property var task
    property var custom
    property var previousProfiles
    property var previousThicknesses
    property string activeId
    property string phase: "initial"
    Flickable {
        anchors.fill: parent
        contentHeight: layout.height
        clip: true
        Columns.GridRoot {
            id: layout
            width: parent.width
            height: column.implicitHeight
            numberOfColumns: 12
            Column {
                id: column
                width: parent.width
                spacing: 24
                Repeater {
                    id: panels
                    model: check.state ? check.state.stepList : []
                    Loader {
                        required property var modelData
                        width: column.width
                        height: item ? item.implicitHeight : 0
                        readonly property Job.BaseJobSetupStep jobSetupStepModel: modelData
                        source: modelData.sectionComponentUrl
                    }
                }
            }
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_state_interface",
            code: typeof error === "string" ? error : "qml_exception", phase,
            factoryCode: factory.error, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function hasCard(item, card) {
        if (item.cardModel === card) return true;
        for (const child of item.children || []) if (hasCard(child, card)) return true;
        return false;
    }
    function visual(item, card) {
        if (typeof item.clicked === "function" && typeof item.selected === "boolean"
            && hasCard(item, card)) return item;
        for (const child of item.children || []) {
            const result = visual(child, card);
            if (result) return result;
        }
        return null;
    }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "native_custom_store");
            phase = "registry";
            settle.start();
        } catch (error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const machine = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes)
                .find(value => value.name === 0).machineType;
            const seed = factory.printerStep(printers, Plugins.Manager.machineTypes, machine, null, 0);
            const initial = resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1});
            state = factory.jobSetup(printers, seed.selectedPrinter, initial,
                {seamline_supported: false, minimize_seamline: false, job_label_supported: false,
                 job_label_enabled: false, bp2_supported: false, bp2_optimized: false,
                 timelapse_supported: false, timelapse_enabled: true, show_descriptions: true, download_url: ""}, [], false);
            verify(state && factory.error === "", "native_working_selection");
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 450
        onTriggered: {
            try {
                check.verify(panels.count === 4, "all_original_steps_present");
                for (let i = 0; i < panels.count; ++i)
                    check.verify(panels.itemAt(i).status === Loader.Ready && panels.itemAt(i).height > 0,
                        "original_step_loaded");
                const steps = check.state.stepList;
                if (check.phase === "initial") {
                    const white = steps[1].materialSelectionModel.listModels.find(card => card.title === "White");
                    const control = check.visual(panels.itemAt(1).item, white);
                    check.verify(control && !control.selected && control.width > 0 && control.height > 0,
                        "original_material_card_is_actionable");
                    check.previousThicknesses = steps[2].layerThicknessSelectionModel;
                    check.previousProfiles = steps[3].printSettingSelectionModel;
                    control.clicked();
                    check.verify(check.state.materialCode === "FLGPWH05"
                        && check.state.printSetting.versionedMaterialCode === "FLGPWH05",
                        "original_material_click_propagates");
                    check.phase = "material";
                    settle.start();
                } else if (check.phase === "material") {
                    check.verify(steps[2].layerThicknessSelectionModel !== check.previousThicknesses
                        && steps[3].printSettingSelectionModel !== check.previousProfiles,
                        "dependent_original_grids_replaced");
                    check.verify(check.previousThicknesses.cardList.length > 0
                        && check.previousProfiles.cardList.length > 0, "transition_models_survive_replacement");
                    const white = steps[1].materialSelectionModel.listModels.find(card => card.title === "White");
                    check.verify(check.visual(panels.itemAt(1).item, white).selected, "material_highlight_updated");
                    check.custom = check.state.printSetting.qml_copyAndMakeCustom();
                    check.custom.name = "Linked registry λ";
                    check.task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(check.custom, check.storeMessage);
                    check.task.returning.connect(check.stored);
                    check.task.start();
                } else if (check.phase === "registry") {
                    const profiles = steps[3].printSettingSelectionModel;
                    const card = profiles.cardList.find(value => value.title === check.custom.name);
                    const control = check.visual(panels.itemAt(3).item, card);
                    check.verify(card, "registry_adds_profile");
                    check.verify(control, "new_profile_rendered");
                    check.verify(!control.selected, "registry_preserves_previous_profile_selection");
                    control.clicked();
                    check.verify(check.state.printSettingName === check.custom.name
                        && String(check.state.printSetting.id) === String(check.custom.id),
                        "original_custom_profile_click_propagates");
                    check.verify(check.state.updatedPrintSetting().qml_reduceToKnobs().getKeyValuePairs()
                        .Form4_Print.camera_timelapseVideo_enabled === true, "options_survive_registry_cascade");
                    check.phase = "selected";
                    settle.start();
                } else {
                    const card = steps[3].printSettingSelectionModel.cardList.find(value => value.title === check.custom.name);
                    check.verify(check.visual(panels.itemAt(3).item, card).selected, "custom_profile_highlight_updated");
                    check.state.refresh();
                    check.verify(check.state.printSettingName === check.custom.name, "valid_custom_edit_survives_refresh");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "interface_edits_preserve_project");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
