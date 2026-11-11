import QtQml
import LibPreForm.Native 1.0 as Native
Timer {
    running:true
    interval:1
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    onTriggered: {
        const step=factory.orientationStep(0,0);
        if (!step || step.orientationSelectionModel.cardList.length !== 4 || factory.orientationSettings(step).enabled) {
            console.error(JSON.stringify({event:"test_failure",case:"job_setup_orientation_no_sdk",code:"pure_orientation_requires_sdk"}));
            Qt.exit(1);
        } else Qt.exit(0);
    }
}
