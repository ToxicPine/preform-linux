import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import UI.Controllers 1.0 as Controllers
import PreFormPluginManager 1.0 as Plugins

Window {
    id: check
    width: 720
    height: 220
    visible: true
    color: "white"
    property UI.AddPrinterWidgetController controller
    property var retainedError
    property var discarded
    property int phase: 0
    property int resets: 0
    property int notifications: 0
    readonly property Component owner: Component {
        UI.AddPrinterWidgetController {
            printerListProvider: Plugins.Manager.printersListProvider
            formuleConnectionManager: Plugins.Manager.formuleConnectionManager
        }
    }
    UI.AddPrinterWidget {
        id: widget
        width: 640
        height: 44
        anchors.centerIn: parent
        contentWidth: 560
        contentHeight: 44
        printerListProvider: Plugins.Manager.printersListProvider
        formuleConnectionManager: Plugins.Manager.formuleConnectionManager
    }
    Connections {
        target: check.controller
        function onResetInputFields() { ++check.resets; }
        function onStateChanged() { ++check.notifications; }
        function onPrinterAdded(printer) { check.fail("unexpected_loopback_printer"); }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "add_printer",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function advance(milliseconds) { sequence.interval = milliseconds; sequence.start(); }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const candidates = Array.from(widget.resources).filter(value => typeof value.doFindPrinter === "function");
            verify(candidates.length === 1, "original_widget_owns_native_controller");
            controller = candidates[0];
            verify(controller.state === Controllers.AddPrinterWidgetState.Initial, "original_initial_state");
            verify(controller.formuleConnectionManager === Plugins.Manager.formuleConnectionManager
                && controller.printerListProvider === Plugins.Manager.printersListProvider, "native_provider_bindings");
            retainedError = controller.errorToastModel;
            verify(retainedError.message === "" && controller.successToastModel.message === "Connected to  ()",
                "owning_initial_toast_snapshots");
            widget.children.find(item => item.visible && typeof item.clicked === "function").clicked();
            verify(controller.state === Controllers.AddPrinterWidgetState.EnterPrinterAddress && resets === 1,
                "original_add_button_opens_address_entry");
            controller.onEnterPrinterAddressCancelled();
            verify(controller.state === Controllers.AddPrinterWidgetState.Initial, "address_entry_cancel");
            discarded = owner.createObject(check);
            discarded.onWorkflowInitiated();
            discarded.printerAddress = "127.0.0.1";
            discarded.doFindPrinter();
            discarded.destroy();
            controller.onWorkflowInitiated();
            controller.printerAddress = "127.0.0.1";
            const before = notifications;
            controller.printerAddress = "127.0.0.1";
            verify(notifications === before, "repeat_address_is_silent");
            controller.doFindPrinter();
            verify(controller.state === Controllers.AddPrinterWidgetState.FindingPrinter,
                "native_lookup_and_tcp_discovery_start");
            verify(Plugins.Manager.formuleConnectionManager.qml_getConnection("127.0.0.1") !== null,
                "actual_sdk_tcp_connection_created");
            controller.doFindPrinterCancelled();
            verify(controller.state === Controllers.AddPrinterWidgetState.Initial, "discovery_cancel");
            advance(5000);
        } catch (error) { fail(error); }
    })
    Timer {
        id: sequence
        onTriggered: {
            try {
                if (check.phase === 0) {
                    check.verify(check.discarded === null, "controller_destroyed_with_pending_timer");
                    check.controller.onWorkflowInitiated();
                    check.controller.doFindPrinter();
                    check.verify(check.controller.state === Controllers.AddPrinterWidgetState.FindingPrinter, "retry_starts");
                    check.phase = 1;
                    check.advance(16000);
                } else if (check.phase === 1) {
                    check.verify(check.controller.state === Controllers.AddPrinterWidgetState.FindingPrinter,
                        "cancelled_search_deadline_cannot_expire_retry");
                    check.phase = 2;
                    check.advance(4500);
                } else if (check.phase === 2) {
                    check.verify(check.controller.state === Controllers.AddPrinterWidgetState.NotifyError,
                        "original_twenty_second_timeout");
                    check.verify(check.controller.errorToastModel.message === "Failed to connect to (127.0.0.1)"
                        && check.retainedError.message === "", "original_error_text_and_snapshot_lifetime");
                    check.phase = 3;
                    check.advance(5200);
                } else {
                    check.verify(check.controller.state === Controllers.AddPrinterWidgetState.Initial,
                        "original_five_second_toast_dismissal");
                    check.controller.onDismissed();
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 60000; running: true; onTriggered: check.fail("timeout") }
}
