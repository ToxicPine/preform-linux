import QtQuick
import QtQuick.Window
import QtWebEngine
import UI.DashboardApp 1.0 as DashboardUI
import DashboardConnectionManager 1.0 as Dashboard
import NativeDashboardFixture 1.0

Window {
    id: check
    width: 480
    height: 240
    visible: true
    readonly property DashboardFixture fixture: DashboardFixture {}
    readonly property var profile: bridge.webEngineProfile
    property var firstManager
    property var secondManager
    property string phase: "initial"
    property int managerSignals: 0
    property int cookieSignals: 0
    property int ticks: 0
    property bool scriptReady: false
    property bool queryBusy: false
    property bool cookiesMatch: false
    property string expectedToken: ""
    DashboardUI.DashboardWebEngineProfileBridge {
        id: bridge
        onConnectionManagerChanged: check.managerSignals++
        onCookieChanged: check.cookieSignals++
    }
    Component {
        id: temporaryBridge
        DashboardUI.DashboardWebEngineProfileBridge {}
    }
    WebEngineView {
        id: browser
        anchors.fill: parent
        profile: check.profile
        onLoadingChanged: info => {
            if (info.status === WebEngineView.LoadFailedStatus) {
                check.fail("page_load");
            } else if (info.status === WebEngineView.LoadSucceededStatus) {
                browser.runJavaScript("document.title", title => {
                    if (title !== "Dashboard profile fixture") check.fail("javascript");
                    else check.scriptReady = true;
                });
            }
        }
    }
    function verify(condition, code) {
        if (!condition) throw code;
    }
    function fail(code) {
        console.error(JSON.stringify({event: "test_failure", case: "dashboard_profile", code: code,
            phase: phase, script_ready: scriptReady, profile_state: fixture.profileState(bridge)}));
        Qt.exit(1);
    }
    function queryCookies() {
        if (!scriptReady || queryBusy || cookiesMatch) return;
        const expected = phase === "restore" ? {"morpfer-fixture-marker": "persistent-fixture"} : {
            flpc: expectedToken,
            locale: '{"region":"us","language":"en","currency":"USD"}',
            "hide-region-bar": "true",
            dashboardInPreForm: "true",
            dashboardHeaderInPreForm: "true"
        };
        const queryPhase = phase;
        queryBusy = true;
        browser.runJavaScript("(() => { const cookies = {};"
            + "for (const part of document.cookie.split(';')) { const at = part.indexOf('=');"
            + "if (at >= 0) cookies[part.slice(0, at).trim()] = part.slice(at + 1); }"
            + "const expected = " + JSON.stringify(expected) + "; try {"
            + "if ('locale' in expected) cookies.locale = decodeURIComponent(cookies.locale);"
            + "return Object.keys(expected).every(key => cookies[key] === expected[key]);"
            + "} catch { return false; } })()", matches => {
                if (check.phase === queryPhase) check.cookiesMatch = matches === true;
                check.queryBusy = false;
            });
    }
    Component.onCompleted: {
        try {
            verify(profile !== null && profile !== undefined, "profile_present");
            verify(profile.storageName === "Default", "profile_name");
            verify(profile.offTheRecord === false, "persistent_profile");
            verify(profile.httpUserAgent === "PreForm 3.64.2.665", "user_agent");
            verify(profile.httpCacheType === WebEngineProfile.DiskHttpCache
                && profile.httpCacheMaximumSize === 30000000, "disk_cache");
            verify(profile.persistentCookiesPolicy === WebEngineProfile.AllowPersistentCookies,
                "cookie_policy");
            verify(profile.persistentStoragePath.length > 0 && profile.cachePath.length > 0,
                "storage_paths");
            verify(bridge.connectionManager === null, "initial_manager");
            verify(fixture.observe(profile), "observe");
            const restoring = fixture.restoring();
            browser.loadHtml("<!doctype html><title>Dashboard profile fixture</title>"
                + "<body>Dashboard profile fixture</body>",
                restoring ? "http://example.invalid/" : "http://formlabs.com/");
            if (restoring) {
                phase = "restore";
                return;
            }
            firstManager = fixture.manager(Dashboard.DashboardConnectionManager);
            secondManager = fixture.manager(Dashboard.DashboardConnectionManager);
            verify(firstManager && secondManager, "native_managers");
            verify(fixture.setToken(firstManager, "fixture-first"), "native_token");
            bridge.connectionManager = firstManager;
            verify(managerSignals === 1 && cookieSignals === 1, "initial_signals");
            bridge.connectionManager = firstManager;
            verify(managerSignals === 1 && cookieSignals === 1, "unchanged_manager");
            phase = "first";
        } catch (code) { fail(code); }
    }
    Timer {
        interval: 25
        running: true
        repeat: true
        onTriggered: {
            try {
                verify(++check.ticks < 2000, "deadline");
                if (["refresh", "replacement", "restore"].includes(check.phase)) check.queryCookies();
                switch (check.phase) {
                case "restore":
                    if (!check.cookiesMatch) return;
                    Qt.exit(0);
                    break;
                case "first":
                    if (!check.scriptReady || !check.fixture.originalCookies(check.profile, "fixture-first")) return;
                    verify(check.fixture.setToken(check.firstManager, "fixture-refresh"), "refresh");
                    verify(check.cookieSignals === 2, "refresh_signal");
                    check.expectedToken = "fixture-refresh";
                    check.cookiesMatch = false;
                    check.phase = "refresh";
                    break;
                case "refresh":
                    if (!check.cookiesMatch) return;
                    verify(check.fixture.mark(check.profile), "mark");
                    check.phase = "logout-mark";
                    break;
                case "logout-mark":
                    if (!check.fixture.marked(check.profile)) return;
                    verify(check.fixture.endSession(check.firstManager), "end_session");
                    verify(check.cookieSignals === 4, "logout_signals");
                    check.phase = "logout";
                    break;
                case "logout":
                    if (check.fixture.marked(check.profile)
                        || !check.fixture.originalCookies(check.profile, "")) return;
                    verify(check.fixture.setToken(check.secondManager, "fixture-second"), "second_token");
                    bridge.connectionManager = check.secondManager;
                    verify(check.managerSignals === 2 && check.cookieSignals === 5, "replacement_signals");
                    check.expectedToken = "fixture-second";
                    check.cookiesMatch = false;
                    check.phase = "replacement";
                    break;
                case "replacement":
                    if (!check.cookiesMatch) return;
                    verify(check.fixture.setToken(check.firstManager, "fixture-obsolete"), "old_token");
                    verify(check.fixture.endSession(check.firstManager), "old_logout");
                    verify(check.cookieSignals === 5, "old_manager_disconnected");
                    verify(check.fixture.release(check.secondManager), "manager_release");
                    verify(bridge.connectionManager === null, "weak_manager");
                    verify(check.cookieSignals === 5 && check.managerSignals === 2, "weak_pointer_silent");
                    bridge.connectionManager = null;
                    verify(check.managerSignals === 2, "unchanged_null");
                    bridge.connectionManager = check.firstManager;
                    verify(check.managerSignals === 3 && check.cookieSignals === 6, "reconnect");
                    bridge.connectionManager = null;
                    verify(check.managerSignals === 4 && check.cookieSignals === 6, "clear_manager");
                    verify(check.fixture.setToken(check.firstManager, "fixture-detached"), "detached_token");
                    verify(check.cookieSignals === 6, "detached_silent");
                    const temporary = temporaryBridge.createObject(check);
                    verify(temporary !== null, "temporary_bridge");
                    temporary.connectionManager = check.firstManager;
                    temporary.destroy();
                    check.phase = "destroyed";
                    break;
                case "destroyed":
                    verify(check.fixture.setToken(check.firstManager, "fixture-after-destruction"),
                        "destroyed_bridge_disconnected");
                    verify(check.fixture.release(check.firstManager), "first_release");
                    verify(check.fixture.mark(check.profile), "persistent_marker");
                    check.phase = "persist";
                    break;
                case "persist":
                    if (!check.fixture.marked(check.profile)) return;
                    // Profile destruction flushes its persistent cookie store.
                    Qt.exit(0);
                    break;
                }
            } catch (code) { check.fail(code); }
        }
    }
}
