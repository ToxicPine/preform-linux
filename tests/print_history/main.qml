import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import UI.Base as Base
import DashboardConnectionManager 1.0 as Dashboard
import FeatureFlags 1.0 as Flags
import NativeHistoryFixture 1.0

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    color: "#f5f5f5"
    readonly property var applicationWindow: check
    readonly property HistoryFixture fixture: HistoryFixture {}
    readonly property UI.PrintHistory history: UI.PrintHistory {}
    readonly property UI.FilteredPrintHistory filtered: UI.FilteredPrintHistory { sourceModel: check.history }
    property var firstManager
    property var secondManager
    property var snapshot
    property var rows
    property var voting
    property var item
    property string phase: "initial"
    property int hasSignals: 0
    property int unvotedSignals: 0
    property int filterSignals: 0
    property int waited: 0
    property int renderAttempts: 0
    property var observations: ({})
    Connections {
        target: history
        function onHasPrintsToShowChanged() { check.hasSignals++; }
        function onUnvotedPrintsChanged() { check.unvotedSignals++; }
    }
    Connections {
        target: filtered
        function onUserIdChanged() { check.filterSignals++; }
    }
    Timer {
        interval: 120000
        running: true
        onTriggered: check.fail("deadline")
    }
    Timer {
        id: wait
        interval: 25
        repeat: true
        onTriggered: {
            try {
                if (++check.waited > 200) throw "vote_reply_deadline";
                if (check.phase === "vote-down") {
                    if (check.fixture.row(check.history, 0).feedbackUrl.toString() === "") return;
                    check.verify(check.history.unvotedPrints === 0
                        && check.fixture.row(check.history, 0).printStatus === UI.PrintData.ThumbsDown,
                        "down_vote_and_feedback");
                    check.phase = "vote-up";
                    check.history.voteThumbsUp(0);
                    return;
                }
                if (check.phase === "vote-up") {
                    if (check.fixture.row(check.history, 0).feedbackUrl.toString() !== "") return;
                    stop();
                    check.verify(check.fixture.row(check.history, 0).printStatus === UI.PrintData.ThumbsUp,
                        "up_vote_and_feedback");
                    check.render();
                }
            } catch (error) { stop(); check.fail(error); }
        }
    }
    Timer {
        id: settled
        interval: 250
        onTriggered: check.finishPolicy()
    }
    Timer {
        id: rendered
        interval: 25
        repeat: true
        onTriggered: {
            try {
                check.observations = {hasPrints: check.voting.hasPrintsToShow, itemHeight: check.item.height,
                    popupOpened: check.fixture.popupOpened(check.voting), listCount: check.fixture.listCount(check.voting)};
                if ((!check.observations.popupOpened || check.observations.itemHeight <= 0 || check.observations.listCount !== 1)
                    && ++check.renderAttempts < 80) return;
                stop();
                check.verify(check.voting.hasPrintsToShow && check.item.height > 0
                    && check.fixture.popupOpened(check.voting) && check.fixture.listCount(check.voting) === 1,
                    "original_controls_content");
                check.verify(check.fixture.clickVote(check.item, false), "original_vote_button");
                check.verify(check.phase === "render-clicked", "original_row_vote_signal");
                const screenshot = check.argument("--screenshot");
                if (screenshot !== "") {
                    check.contentItem.grabToImage(function(result) {
                        if (!result.saveToFile(screenshot)) { check.fail("screenshot_save"); return; }
                        check.finish();
                    });
                } else check.finish();
            } catch (error) { check.fail(error); }
        }
    }
    function argument(name) {
        const index = Qt.application.arguments.indexOf(name);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "print_history", phase: phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "object" && error ? error.lineNumber : null, observations: observations}));
        Qt.exit(1);
    }
    function run(guid, userId, status, vote) {
        return {guid: guid, name: "Job α", material_name: "Grey Resin", layer_thickness_mm: 0.05,
            print_settings_name: "Standard 100 µm", layer_count: 42, elapsed_duration_ms: 125000,
            print_started_at: "2026-05-04T10:15:00Z", print_finished_at: "2026-05-04T10:17:05Z",
            printer: "TEST-SERIAL", user: {id: userId, first_name: "Ada", last_name: "Lovelace"},
            status: status, print_run_success: vote === null ? null : {print_run_success: vote},
            print_thumbnail: {thumbnail: argument("--thumbnail-url")}};
    }
    Component.onCompleted: Qt.callLater(function() {
        try {
            fixture.setLocale("en_US");
            verify(UI.MaterialUiHelpers.qml_formatLayerThickness_mm(0.05) === "0.050\u00a0mm",
                "original_thickness_formatter");
            const root = argument("--test-root");
            verify(fixture.save(history, root + "history.json") && fixture.save(filtered, root + "filtered.json"),
                "save_model_contracts");
            verify(!history.hasPrintsToShow && history.unvotedPrints === 0
                && history.dashboardConnectionManager === null && fixture.count(history) === 0,
                "initial_history");
            verify(filtered.userId === 0 && !filtered.showOnlyMyPrints && !filtered.showOnlyUnvotedPrints,
                "original_filter_defaults");
            verify(JSON.stringify(fixture.roles(history)) === JSON.stringify({"257":"printDataModel","258":"sectionModel","259":"index"}),
                "original_roles");
            verify(fixture.routeLocally(Dashboard.DashboardConnectionManager, argument("--dashboard-root")),
                "local_native_endpoint");
            firstManager = fixture.manager(Dashboard.DashboardConnectionManager);
            secondManager = fixture.manager(Dashboard.DashboardConnectionManager);
            verify(firstManager && secondManager, "native_managers");
            history.dashboardConnectionManager = firstManager;
            rows = [run("a", 22, "FINISHED", null), run("b", 22, "ABORTED", null),
                run("c", 9, "ERROR", null), run("d", 22, "FINISHED", "SUCCESS"),
                run("e", 9, "FINISHED", "FAILURE")];
            rows[4].print_settings_name = "";
            fixture.observe(history);
            verify(fixture.feed(firstManager, rows), "native_history_signal");
            verify(fixture.count(history) === 5 && history.hasPrintsToShow && history.unvotedPrints === 1
                && hasSignals === 1 && unvotedSignals === 1 && fixture.changes().length === 5,
                "initial_incremental_rows");
            snapshot = fixture.row(history, 0);
            verify(fixture.saveValue(snapshot, root + "data.json") && fixture.saveStatus(snapshot, root + "status.json"),
                "save_gadget_contracts");
            verify(snapshot.jobName === "Job α" && snapshot.materialName === "Grey Resin"
                && snapshot.layerThickness_mm === 0.05 && snapshot.layerCount === 42
                && snapshot.totalPrintTime_ms === 125000 && snapshot.printerSerial === "TEST-SERIAL"
                && snapshot.userName === "Ada Lovelace" && snapshot.printStartedAt.length > 0
                && snapshot.printFinishedAt.length > 0 && snapshot.printStatus === UI.PrintData.NoVote
                && snapshot.feedbackUrl.toString() === "" && fixture.row(history, 0, 258) === "Monday",
                "original_row_fields");
            verify(fixture.row(history, 1).printStatus === UI.PrintData.Aborted
                && fixture.row(history, 2).printStatus === UI.PrintData.Failed
                && fixture.row(history, 3).printStatus === UI.PrintData.ThumbsUp
                && fixture.row(history, 4).printStatus === UI.PrintData.ThumbsDown
                && fixture.row(history, 4).printSettingsName.length > 0,
                "statuses_and_native_default_setting");
            fixture.clearChanges();
            fixture.feed(firstManager, rows);
            verify(fixture.changes().length === 0 && hasSignals === 1 && unvotedSignals === 1,
                "equal_history_silent");
            filtered.showOnlyMyPrints = true;
            filtered.userId = 22;
            filtered.userId = 22;
            verify(filterSignals === 1 && fixture.count(filtered) === 3 && fixture.row(filtered, 1, 259) === 1,
                "mine_filter_and_idempotence");
            filtered.showOnlyUnvotedPrints = true;
            verify(fixture.count(filtered) === 1 && fixture.row(filtered, 0, 259) === 0, "combined_filters");
            filtered.userId = 9;
            verify(fixture.count(filtered) === 0, "other_user_unvoted_filter");
            filtered.showOnlyUnvotedPrints = false;
            verify(fixture.count(filtered) === 2 && fixture.row(filtered, 0, 259) === 2
                && fixture.row(filtered, 1, 259) === 4, "filtered_source_indices");
            phase = "updates";
            rows[0].name = "Do not replace cached details";
            rows[0].print_run_success = {print_run_success:"SUCCESS"};
            rows[0].print_thumbnail.thumbnail = argument("--updated-thumbnail-url");
            fixture.feed(firstManager, rows);
            verify(fixture.changes().length === 2 && fixture.changes().every(function(e) {
                return e.event === "data" && e.first === 0 && e.last === 0 && e.roles.length === 1 && e.roles[0] === 257;
            }), "status_and_thumbnail_role_notifications");
            verify(fixture.row(history, 0).jobName === "Job α" && history.unvotedPrints === 0
                && snapshot.printStatus === UI.PrintData.NoVote
                && snapshot.thumbnailUrl.toString() === argument("--thumbnail-url"), "cached_details_and_snapshots");
            fixture.reply(firstManager, {print_run:"a", feedback_url:"https://example.invalid/feedback"});
            verify(fixture.row(history, 0).feedbackUrl.toString() === "https://example.invalid/feedback", "feedback_reply");
            rows[0].print_run_success = null;
            fixture.feed(firstManager, rows);
            verify(fixture.row(history, 0).feedbackUrl.toString() !== "", "non_up_status_preserves_feedback");
            rows[0].print_run_success = {print_run_success:"SUCCESS"};
            fixture.feed(firstManager, rows);
            verify(fixture.row(history, 0).feedbackUrl.toString() === "", "up_transition_clears_feedback");
            fixture.clearChanges();
            fixture.reply(firstManager, {print_run:"missing", feedback_url:null});
            verify(fixture.changes().length === 0, "stale_vote_reply");
            fixture.feed(firstManager, [rows[4], rows[0]]);
            verify(fixture.count(history) === 2 && fixture.row(history, 0, 259) === 0
                && fixture.row(history, 1, 259) === 1
                && fixture.changes()[0].event === "insert" && fixture.changes()[0].first === 0
                && fixture.changes()[fixture.changes().length - 1].event === "remove", "reorder_insert_and_trim");
            fixture.feed(firstManager, []);
            verify(!history.hasPrintsToShow && history.unvotedPrints === 0 && hasSignals === 2,
                "empty_history");
            phase = "locale";
            fixture.setLocale("de_DE");
            verify(UI.MaterialUiHelpers.qml_formatLayerThickness_mm(0.05) === "0,050\u00a0mm",
                "localized_thickness_formatter");
            fixture.feed(firstManager, [run("locale", 22, "FINISHED", null)]);
            verify(fixture.row(history, 0, 258) === "Montag"
                && fixture.row(history, 0).printStartedAt !== snapshot.printStartedAt, "localized_dates");
            fixture.setLocale("en_US");
            phase = "malformed";
            fixture.feed(firstManager, [{}]);
            const empty = fixture.row(history, 0);
            verify(empty.jobName === "" && empty.materialName === "" && empty.layerThickness_mm === 0
                && empty.layerCount === 0 && empty.totalPrintTime_ms === 0 && empty.userName === ""
                && empty.printerSerial === "" && empty.printStartedAt === "" && empty.printFinishedAt === ""
                && empty.printStatus === UI.PrintData.NoVote && empty.thumbnailUrl.toString() === "",
                "missing_json_defaults");
            fixture.feed(firstManager, [{guid:"bad", name:42, layer_thickness_mm:"0.05", layer_count:[],
                elapsed_duration_ms:"123", user:{}, print_run_success:{}}]);
            const bad = fixture.row(history, 0);
            verify(bad.jobName === "" && bad.layerThickness_mm === 0 && bad.layerCount === 0
                && bad.totalPrintTime_ms === 0 && bad.userName === " "
                && bad.printStatus === UI.PrintData.ThumbsDown, "wrong_json_types");
            phase = "provider";
            history.dashboardConnectionManager = secondManager;
            fixture.feed(firstManager, []);
            verify(fixture.count(history) === 1, "old_provider_disconnected");
            fixture.feed(secondManager, []);
            fixture.feed(secondManager, [run("vote-test", 22, "FINISHED", null)]);
            history.dashboardConnectionManager = secondManager;
            fixture.clearChanges();
            fixture.reply(secondManager, {print_run:"vote-test", feedback_url:null});
            verify(fixture.changes().length === 1, "same_manager_not_duplicated");
            verify(fixture.releaseManager(firstManager), "old_manager_released");
            history.voteThumbsUp(-1);
            history.voteThumbsDown(500);
            verify(history.unvotedPrints === 1, "stale_delegate_ignored");
            phase = "vote-down";
            history.voteThumbsDown(0);
            verify(history.unvotedPrints === 0 && fixture.row(history, 0).printStatus === UI.PrintData.ThumbsDown,
                "optimistic_down_vote");
            wait.start();
        } catch (error) { fail(error); }
    });
    function render() {
        phase = "render";
        fixture.feed(Dashboard.DashboardConnectionManager, [run("ui-vote", 22, "FINISHED", null)]);
        const votingComponent = Qt.createComponent("qrc:/lib/UI/qml/UI/HeaderBar/PrintVoting.qml");
        verify(votingComponent.status === Component.Ready, "original_voting_component");
        voting = votingComponent.createObject(check.contentItem, {x:1000, y:20});
        verify(voting !== null, "original_voting_created");
        // The original voting control owns its own model; feed after it subscribes.
        fixture.feed(Dashboard.DashboardConnectionManager, [run("ui-vote", 22, "FINISHED", null)]);
        const itemComponent = Qt.createComponent("qrc:/lib/UI/qml/UI/HeaderBar/PrintHistoryItem.qml");
        verify(itemComponent.status === Component.Ready, "original_row_component");
        item = itemComponent.createObject(check.contentItem, {x:100, y:500, width:750,
            printData: snapshot});
        verify(item !== null, "original_row_created");
        item.thumbsDown.connect(function() { check.phase = "render-clicked"; });
        verify(fixture.openPopup(voting), "original_popup_open");
        rendered.start();
    }
    function finish() {
        try {
            phase = "feature-policy";
            verify(!fixture.historyEnabled(secondManager) && !fixture.historyEnabled(Dashboard.DashboardConnectionManager),
                "initial_native_feature_policy");
            Flags.DynamicManager.qml_setOverride("preform-flag-printvoting", true);
            verify(fixture.historyEnabled(secondManager) && fixture.historyEnabled(Dashboard.DashboardConnectionManager),
                "native_feature_policy_enabled");
            Flags.DynamicManager.qml_setOverride("preform-flag-printvoting", false);
            verify(!fixture.historyEnabled(secondManager) && !fixture.historyEnabled(Dashboard.DashboardConnectionManager)
                && fixture.count(history) === 0 && !voting.hasPrintsToShow, "native_feature_policy_disabled");
            settled.start();
        } catch (error) { fail(error); }
    }
    function finishPolicy() {
        try {
            verify(fixture.releaseManager(secondManager) && history.dashboardConnectionManager === null,
                "weak_manager_lifetime");
            verify(snapshot.jobName === "Job α" && snapshot.printStatus === UI.PrintData.NoVote,
                "retained_gadget_lifetime");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
