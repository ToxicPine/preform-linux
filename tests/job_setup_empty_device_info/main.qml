import QtQuick
import LibPreForm.Native 1.0 as Native

Item {
    id: check
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject controller: QtObject {}
    property QtObject model
    property QtObject retired
    property var owner
    readonly property bool withSdk: Qt.application.arguments.includes("--vendor-library")
    Loader { id: view; width: 400 }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_empty_device_info",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            model = factory.emptyDeviceInfo();
            verify(model && factory.error === "", "construct_empty_model_without_sdk");
            verify(!model.visible && model.title === ""
                && model.sectionComponentUrl.toString() === "qrc:/qt/qml/UI/JobSetup/SidePanel/EmptyDeviceInfoView.qml",
                "original_hidden_empty_section");
            // The resource module's implicit singleton imports require the SDK,
            // although the empty native model itself has no SDK dependency.
            if (withSdk) {
                view.setSource(model.sectionComponentUrl, {model: model, controller: controller});
                verify(view.status === Loader.Ready && view.item && view.item.children.length === 0,
                    "original_empty_component_loads");
            }
            owner = factoryComponent.createObject(check);
            retired = owner.emptyDeviceInfo();
            verify(retired && retired !== model && !retired.visible, "independent_empty_models");
            owner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(retired === null && model && !model.visible && (!withSdk || view.item.model === model),
                    "model_lifetime_follows_its_owner");
                Qt.exit(0);
            } catch (error) { fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 30000; running: true; onTriggered: check.fail("timeout") }
}
