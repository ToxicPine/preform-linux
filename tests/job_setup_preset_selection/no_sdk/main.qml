import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    running: true
    interval: 1
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    onTriggered: {
        if (factory.presetSelection([],null) !== null || factory.error !== "NativeServicesUnavailable") {
            console.error(JSON.stringify({event:"test_failure",case:"job_setup_preset_selection_no_sdk",code:"native_dependency_not_reported"}));
            Qt.exit(1);
        } else Qt.exit(0);
    }
}
