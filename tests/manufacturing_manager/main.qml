import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import FormNow 1.0 as FormNow
import Task 1.0 as Task
import DashboardConnectionManager 1.0 as Dashboard
import DataCollectionConsent 1.0 as Consent
import FeatureFlags 1.0 as Flags
import UI 1.1 as UI
import NativeManufacturingFixture 1.0

Window {
    id: check
    width: 1440
    height: 900
    readonly property var applicationWindow: check
    readonly property ManufacturingFixture fixture: ManufacturingFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property var manager: FormNow.Manager
    property string phase: "initial"
    property var quoteContinuation: null
    property var delayContinuation: null
    property var loadTask
    property var uploadTask
    property var future
    property var firstManager
    property var secondManager
    property var dialogComponent
    property var dialog
    property int availableSignals: 0
    property bool quoteReentry: false
    property bool quoteReentered: false
    property int orderingChanges: 0

    function verify(ok, code) { if (!ok) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    function fail(error) {
        fixture.reportFailure(JSON.stringify({event:"test_failure",case:"manufacturing_manager",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            updating:manager.isQuoteUpdating,available:manager.quoteAvailable,
            price:manager.estimatedPrice,supported:manager.materialSupported}));
        Qt.exit(1);
    }
    function safely(action) { try { action(); } catch(error) { fail(error); } }
    function get(route, action) {
        const request = new XMLHttpRequest();
        request.onreadystatechange = function() {
            if (request.readyState !== XMLHttpRequest.DONE) return;
            safely(() => {
                verify(request.status === 200, "fixture_http_status");
                action(JSON.parse(request.responseText));
            });
        };
        request.open("GET", argument("--backend") + route);
        request.send();
    }
    function configure(scenario, action) { get("/control/" + scenario, action); }
    function after(milliseconds, action) {
        delayContinuation = action;
        delay.interval = milliseconds;
        delay.restart();
    }
    function awaitQuote(action) {
        verify(manager.isQuoteUpdating, "quote_started");
        quoteContinuation = action;
    }
    function updateScene() {
        manager.qml_sceneUpdateHandler(Native.ProjectInfo.scene, Native.ProjectInfo.activeKnobs);
    }
    function load(name, action) {
        loadTask = loader.createTask(argument("--" + name + "-project"));
        verify(loadTask && loader.error === "", "project_task_created");
        loadTask.returning.connect(status => safely(() => {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "project_applied");
            action();
        }));
        loadTask.start();
    }
    function verifyQuote(price) {
        verify(manager.quoteAvailable && !manager.isQuoteUpdating && manager.materialSupported,
            "quote_available");
        verify(manager.estimatedPrice === price && manager.estimatedLeadTime_days === 7
            && manager.customQuoteText === "Fixture quote λ" && manager.quoteUnavailableMessage === "",
            "original_quote_values");
    }
    function orderingPreference() {
        const preferences = UI.UiPreferencesRegistry;
        const consent = Consent.QmlDataCollectionConsent;
        const flag = "preform-flag-formNowOrdering";
        Flags.DynamicManager.qml_setOverride(flag, true);
        verify(Flags.DynamicManager.formNowOrderingEnabled, "ordering_feature_override");
        verify(!preferences.getShowOrderPrintedPartsButton(), "ordering_requires_device_consent");
        preferences.showOrderPrintedPartsButtonChanged.connect(() => ++orderingChanges);
        consent.setUserAnswer(true, false);
        verify(preferences.showOrderPrintedPartsButton && orderingChanges === 1, "consent_refreshes_ordering_default");
        consent.setUserAnswer(false, false);
        verify(!preferences.showOrderPrintedPartsButton && orderingChanges === 2, "refusal_refreshes_ordering_default");
        preferences.setShowOrderPrintedPartsButton(true);
        verify(preferences.showOrderPrintedPartsButton && orderingChanges === 3, "explicit_ordering_choice");
        Flags.DynamicManager.qml_setOverride(flag, false);
        verify(!preferences.showOrderPrintedPartsButton && orderingChanges === 4, "ordering_feature_gates_saved_choice");
        Flags.DynamicManager.qml_setOverride(flag, true);
        verify(preferences.showOrderPrintedPartsButton && orderingChanges === 5, "ordering_choice_survives_feature_change");
        preferences.setShowOrderPrintedPartsButton(false);
        preferences.setShowOrderPrintedPartsButton(false);
        verify(!preferences.showOrderPrintedPartsButton && orderingChanges === 6, "ordering_notifications_once");
    }
    function firstQuote() {
        phase = "first_quote";
        updateScene();
        awaitQuote(() => {
            verifyQuote(12.5);
            dialogComponent = Qt.createComponent("qrc:/lib/FormNow/qml/ManufacturingQuotingDialog.qml", Component.PreferSynchronous);
            verify(dialogComponent.status === Component.Ready, "original_dialog_ready");
            dialog = dialogComponent.createObject(check);
            verify(dialog, "original_dialog_created");
            after(25, () => {
                verify(fixture.hasText(dialog, "$12.50"), "original_dialog_price");
                verify(fixture.hasText(dialog, "Ships in 7 Business Days • US addresses only"), "original_dialog_lead_time");
                disabledQuote();
            });
        });
    }
    function disabledQuote() {
        phase = "disabled";
        manager.quoteRequestsEnabled = false;
        verify(!manager.quoteAvailable && !manager.isQuoteUpdating && manager.estimatedPrice === 12.5
            && manager.estimatedLeadTime_days === 7 && manager.customQuoteText === "Fixture quote λ", "disabled_preserves_amounts");
        const signals = availableSignals;
        manager.quoteRequestsEnabled = false;
        verify(availableSignals === signals, "repeated_enabled_assignment_silent");
        manager.quoteRequestsEnabled = true;
        awaitQuote(() => {
            verifyQuote(12.5);
            phase = "geometry";
            load("geometry", () => get("/state", before => {
                updateScene();
                verify(!manager.isQuoteUpdating && manager.quoteAvailable, "geometry_rebuild_does_not_start");
                after(100, () => get("/state", state => {
                    verify(state.quotes.length === before.quotes.length, "geometry_sent_no_quote");
                    configure("geometry", () => {
                        manager.qml_startQuoteRecalculation();
                        awaitQuote(() => { verifyQuote(3.75); unsupportedQuote(); });
                    });
                }));
            }));
        });
    }
    function unsupportedQuote() {
        phase = "unsupported";
        configure("unsupported", () => {
            manager.qml_startQuoteRecalculation();
            awaitQuote(() => {
                verify(!manager.quoteAvailable && !manager.materialSupported && manager.estimatedPrice === 0
                    && manager.estimatedLeadTime_days === 0 && manager.customQuoteText === "", "material_rejection");
                verify(manager.quoteUnavailableMessage === "translated:The selected material is not available for ordering through Form Now.", "material_message_translation");
                updateScene();
                verify(!manager.materialSupported && !manager.isQuoteUpdating, "geometry_keeps_material_rejection");
                configure("success", () => load("material", () => {
                    updateScene();
                    verify(manager.materialSupported, "identity_resets_material_support");
                    awaitQuote(() => { verifyQuote(12.5); ordinaryRejection(); });
                }));
            });
        });
    }
    function ordinaryRejection() {
        phase = "rejection";
        configure("reject", () => {
            manager.qml_startQuoteRecalculation();
            awaitQuote(() => {
                verify(!manager.quoteAvailable && manager.materialSupported && manager.estimatedPrice === 0
                    && manager.quoteUnavailableMessage === "Local quote fixture rejection", "ordinary_rejection");
                configure("http_error", () => {
                    manager.qml_startQuoteRecalculation();
                    awaitQuote(() => {
                        verify(!manager.quoteAvailable && manager.materialSupported && manager.quoteUnavailableMessage.length > 0, "network_failure");
                        configure("invalid", () => {
                            manager.qml_startQuoteRecalculation();
                            awaitQuote(() => {
                                verify(!manager.quoteAvailable && manager.quoteUnavailableMessage.length > 0, "invalid_quote_reply");
                                configure("success", () => {
                                    manager.qml_startQuoteRecalculation();
                                    awaitQuote(staleQuote);
                                });
                            });
                        });
                    });
                });
            });
        });
    }
    function staleQuote() {
        phase = "stale_quote";
        verifyQuote(12.5);
        configure("slow", () => {
            manager.qml_startQuoteRecalculation();
            verify(manager.isQuoteUpdating, "slow_quote_started");
            after(100, () => {
                updateScene();
                verify(!manager.isQuoteUpdating, "scene_cancels_pending_quote");
                after(1200, () => {
                    verifyQuote(12.5);
                    loginQuote();
                });
            });
        });
    }
    function loginQuote() {
        phase = "login";
        configure("success", () => {
            firstManager = fixture.manager(Dashboard.DashboardConnectionManager);
            secondManager = fixture.manager(Dashboard.DashboardConnectionManager);
            verify(firstManager && secondManager, "native_dashboard_managers");
            verify(fixture.setToken(firstManager, "fixture-first"), "first_token");
            manager.qml_setDashboardConnectionManager(firstManager);
            verify(fixture.setToken(firstManager, "fixture-refresh"), "refresh_token");
            awaitQuote(() => {
                verifyQuote(12.5);
                verify(fixture.setToken(secondManager, "fixture-second"), "second_token");
                manager.qml_setDashboardConnectionManager(secondManager);
                get("/state", before => {
                    verify(fixture.setToken(firstManager, "fixture-old"), "old_token");
                    after(100, () => get("/state", state => {
                        verify(state.quotes.length === before.quotes.length, "old_dashboard_disconnected");
                        verify(fixture.setToken(secondManager, "fixture-second-refresh"), "second_refresh");
                        awaitQuote(() => {
                            verifyQuote(12.5);
                            verify(fixture.release(secondManager), "weak_dashboard_destruction");
                            secondManager = null;
                            verify(fixture.release(firstManager), "old_dashboard_destruction");
                            firstManager = null;
                            manager.qml_startQuoteRecalculation();
                            awaitQuote(reentrantQuote);
                        });
                    }));
                });
            });
        });
    }
    function reentrantQuote() {
        phase = "reentrant_quote";
        manager.quoteRequestsEnabled = false;
        quoteReentry = true;
        manager.quoteRequestsEnabled = true;
        awaitQuote(() => {
            verify(quoteReentered, "quote_observer_reentered");
            verifyQuote(12.5);
            quoteReentry = false;
            phase = "upload";
            load("first", () => {
                future = Task.FuturePrimitiveFactory.qml_makeFutureUrlResult();
                uploadTask = manager.qml_makeManufacturingQuoteUploadTask(Native.ProjectInfo.scene, Native.ProjectInfo.activeKnobs, future);
                verify(uploadTask && uploadTask.returnStatus === Task.I_Task.Initial, "manager_native_upload_task");
                uploadTask.returning.connect(status => safely(() => {
                    verify(status === Task.I_Task.Succeeded && future.isFinished
                        && future.data.url.toString() === "https://checkout.invalid/native"
                        && future.data.errorString === "", "manager_native_upload_result");
                    fixture.save(manager, argument("--test-root") + "contract.json");
                    dialog.destroy();
                    dialog = null;
                    Qt.exit(0);
                }));
                uploadTask.start();
            });
        });
    }
    Connections {
        target: check.manager
        function onQuoteAvailableChanged() {
            ++check.availableSignals;
            if (check.quoteReentry && !check.quoteReentered && check.manager.quoteAvailable) {
                check.quoteReentered = true;
                check.manager.qml_startQuoteRecalculation();
            }
        }
    }
    Timer {
        id: delay
        onTriggered: {
            const action = check.delayContinuation;
            check.delayContinuation = null;
            if (action) check.safely(action);
        }
    }
    Timer {
        interval: 10
        repeat: true
        running: true
        onTriggered: {
            if (check.quoteContinuation && !check.manager.isQuoteUpdating) {
                const action = check.quoteContinuation;
                check.quoteContinuation = null;
                check.safely(action);
            }
        }
    }
    Timer { interval: 180000; running: true; onTriggered: check.fail("deadline") }
    Component.onCompleted: safely(() => {
        orderingPreference();
        verify(!manager.quoteRequestsEnabled && !manager.quoteAvailable && !manager.isQuoteUpdating
            && manager.quoteUnavailableMessage === "" && manager.estimatedPrice === 0
            && manager.estimatedLeadTime_days === 0 && manager.customQuoteText === ""
            && manager.materialSupported, "original_initial_values");
        verify(fixture.installTranslator(), "fixture_translator");
        manager.quoteRequestsEnabled = true;
        verify(manager.quoteUnavailableMessage === "translated:Import Model for Instant Quote"
            && !manager.isQuoteUpdating, "empty_scene_translation");
        load("first", firstQuote);
    })
}
