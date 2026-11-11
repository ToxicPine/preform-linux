import QtQuick
import LibPreForm.Native 1.0 as Native
import UI.JobSetup 1.0 as Job
import NativeControllerContractFixture 1.0 as Fixtures

Item {
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Job.JobSetupController controller: Job.JobSetupController {}
    readonly property Fixtures.ControllerContractFixture fixture: Fixtures.ControllerContractFixture {}
    property int presetChanges: 0
    Component.onCompleted: Qt.callLater(()=>{
        const args=Qt.application.arguments;
        const root=args[args.indexOf("--test-root")+1];
        if (!fixture.save(controller,root+"controller.json")
            || !fixture.saveDeviceInterface(factory.emptyDeviceInfo(),root+"device_info.json")) {
            console.error(JSON.stringify({event:"test_failure",case:"job_setup_controller_contract",code:"metadata_save_failed"}));
            Qt.exit(1); return;
        }
        controller.presetTextFieldValueChanged.connect(()=>++presetChanges);
        controller.presetTextFieldValue="Generic field remains inert";
        controller.presetTextFieldValue="";
        if (controller.presetTextFieldValue !== "" || presetChanges !== 0 || controller.showPresetTextField) {
            console.error(JSON.stringify({event:"test_failure",case:"job_setup_controller_contract",code:"generic_preset_field_must_be_inert",presetChanges}));
            Qt.exit(1); return;
        }
        Qt.exit(0);
    });
}
