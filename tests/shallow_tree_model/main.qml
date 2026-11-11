import QtQml
import PartCostEstimation 1.0 as Costs
import LibPreForm.Native 1.0 as Native
import NativeTreeModelFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property TreeModelFixture fixture: TreeModelFixture {}
    property var events: []
    property var report
    property var observations: ({})
    property int destroyedObjects: 0
    property string phase: "create"
    readonly property Component reportFactory: Component {
        Costs.ModelStatisticsListModel {
            property int extension: 19
            Component.onDestruction: ++check.destroyedObjects
            onBackgroundProcessingCompleted: check.events.push("refresh")
            onExpansionChanged: check.events.push("expansion")
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "shallow_tree_model",
            code: typeof error === "string" ? error : "qml_exception", phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            events, destroyedObjects, observations}));
        Qt.exit(1);
    }
    function expectEvents(expected, code) {
        verify(JSON.stringify(events) === JSON.stringify(expected), code);
        events = [];
    }
    onTriggered: {
        try {
            report = reportFactory.createObject(check);
            verify(report && report.extension === 19, "qml_derived_model");
            observations = fixture.inspect(report);
            verify(observations.code === "model" && observations.rows === 0
                && observations.columns === 1 && !observations.valid_index && !observations.valid_data,
                "inherited_native_model");
            const args = Qt.application.arguments;
            const index = args.indexOf("--test-root");
            verify(index >= 0 && fixture.save(report, args[index + 1]), "save_contracts");
            observations.defaults = {sceneType: typeof report.scene, sceneNull: report.scene === null,
                registryType: typeof report.registry, registryNull: report.registry === null,
                enabledType: typeof report.isEnabled, enabled: report.isEnabled};
            verify(report.scene === null && report.registry === null && !report.isEnabled,
                "inherited_properties_defaults");
            const a = "{b5211540-54bf-4d15-bc43-0ea27c98b2d1}";
            const b = "{f0767b44-5e88-4fd6-b966-53e0813f6edb}";
            phase = "expansion";
            report.qml_expandElement(a);
            expectEvents(["refresh", "expansion"], "refresh_before_expansion");
            report.qml_expandElement(fixture.uuid(a));
            report.qml_collapseElement(b);
            expectEvents([], "uuid_identity_and_idempotence");
            verify(fixture.invokeExpand(report, fixture.uuid(b)), "inherited_metacall");
            expectEvents(["refresh", "expansion"], "second_expansion");
            report.qml_collapseElement(a);
            expectEvents(["refresh", "expansion"], "remove_non_tail_uuid");
            report.qml_expandElement(b);
            expectEvents([], "remaining_uuid_retained");
            report.qml_collapseElement(b);
            expectEvents(["refresh", "expansion"], "collapse_last");
            report.qml_expandElement("invalid uuid");
            expectEvents(["refresh", "expansion"], "failed_conversion_defaults_to_null_uuid");
            report.qml_expandElement(17);
            expectEvents([], "null_uuid_idempotent");
            report.qml_collapseElement(null);
            expectEvents(["refresh", "expansion"], "null_uuid_collapse");
            phase = "properties";
            report.scene = Native.ProjectInfo.scene;
            report.registry = Costs.Registry;
            verify(report.scene === Native.ProjectInfo.scene && report.registry === Costs.Registry,
                "typed_properties_after_base_methods");
            report.isEnabled = true;
            report.isEnabled = false;
            report.scene = null;
            report.registry = null;
            observations = fixture.inspect(report);
            verify(report.rowCount() === 0 && observations.code === "model" && observations.rows === 0,
                "base_callbacks_after_properties");
            phase = "destruction";
            report.destroy();
            report = null;
            gc();
            settle.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 25
        onTriggered: {
            try {
                check.verify(check.destroyedObjects === 1, "qml_derived_model_destroyed_once");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer {
        interval: 60000
        running: true
        onTriggered: check.fail("timeout")
    }
}
