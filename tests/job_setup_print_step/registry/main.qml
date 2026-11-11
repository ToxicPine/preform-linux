import QtQuick
import QtQuick.Window
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import Task 1.0 as Task
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 1000
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    readonly property var identifier: ({machine_type_id: "FORM-4-0", required_capabilities: [], versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1})
    readonly property var config: ({seamline_supported: true, minimize_seamline: true,
        job_label_supported: false, job_label_enabled: false, bp2_supported: false, bp2_optimized: false,
        timelapse_supported: true, timelapse_enabled: false, show_descriptions: true, download_url: ""})
    property Job.PrintSettingsStep step
    property Job.GenericJobSetupSelectionModel oldProfiles
    property Job.GenericJobSetupSelectionModel oldSeamline
    property var task
    property var custom
    property int count: 0
    property int replacements: 0
    property string initialId
    property string activeId
    property int phase: 0
    Columns.GridRoot {
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: section
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: check.step !== null
            readonly property Job.BaseJobSetupStep jobSetupStepModel: check.step
            source: check.step ? check.step.sectionComponentUrl : ""
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_step_registry",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            replacements: replacements, factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "native_custom_store");
            phase = 1;
            settle.start();
        } catch (error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const source = resolver.resolve(identifier);
            verify(source, "native_source_profile");
            initialId = String(source.id);
            step = factory.printSettings(identifier, source, config, 4);
            verify(step && factory.error === "", "typed_native_step");
            oldProfiles = step.printSettingSelectionModel;
            oldSeamline = step.seamlineSelectionModel;
            count = oldProfiles.cardList.length;
            step.seamlineSelectionModel.qml_selectCard(step.seamlineSelectionModel.cardList[1]);
            step.timelapseEnabled = true;
            step.printSettingSelectionModelChanged.connect(() => ++replacements);
            custom = source.qml_copyAndMakeCustom();
            custom.name = "Typed refresh λ";
            custom.description = "Native registry refresh fixture";
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 450
        onTriggered: {
            try {
                check.verify(section.status === Loader.Ready && section.item.implicitHeight > 0,
                    "original_component_survives_registry_refresh");
                check.verify(check.replacements > 0 && check.step.printSettingSelectionModel !== check.oldProfiles
                    && check.step.printSettingSelectionModel.cardList.length === check.count + 1,
                    "registry_refresh_adds_native_profile");
                check.verify(check.oldProfiles.cardList.length === check.count && check.oldSeamline.cardList.length === 2,
                    "transition_retains_original_models");
                const before = check.factory.updatedPrintSetting(check.step);
                check.verify(String(before.id) === check.initialId
                    && check.step.seamlineSelectionModel.qml_isCardSelected(check.step.seamlineSelectionModel.cardList[1])
                    && check.step.timelapseEnabled, "refresh_preserves_selection_and_options");
                const card = check.step.printSettingSelectionModel.cardList.find(value => value.title === "Typed refresh λ");
                check.verify(card, "new_native_custom_card");
                check.step.printSettingSelectionModel.qml_selectCard(card);
                const updated = check.factory.updatedPrintSetting(check.step);
                const flags = updated.qml_reduceToKnobs().getKeyValuePairs();
                check.verify(String(updated.id) === String(check.custom.id)
                    && flags.Form4_Print.camera_timelapseVideo_enabled === true
                    && flags.Daguerre_Print.senior_modelGalvoAssignment_enabled === false,
                    "new_custom_profile_receives_current_native_options");
                check.oldSeamline.qml_selectCard(check.oldSeamline.cardList[0]);
                check.verify(check.factory.updatedPrintSetting(check.step).qml_reduceToKnobs().getKeyValuePairs()
                    .Daguerre_Print.senior_modelGalvoAssignment_enabled === false, "old_model_is_disconnected");
                check.verify(Settings.Registry.qml_findPrintSetting(check.custom.id).qml_reduceToKnobs().getKeyValuePairs()
                    .Form4_Print.camera_timelapseVideo_enabled === false, "updated_snapshot_does_not_edit_registry");
                check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                    "registry_actions_preserve_active_scene");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
