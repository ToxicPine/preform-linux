import QtQml
import QtQuick
import QtQuick.Window
import UI.Login 1.0 as Login
import DashboardConnectionManager 1.0 as Dashboard
import NativeUrlsFixture 1.0

Window {
    id: applicationWindow
    width: 1280
    height: 900
    visible: true
    readonly property UrlsFixture fixture: UrlsFixture {}
    Login.LoginPage { anchors.fill: parent; focus: true }
    Timer {
        interval: 100
        running: true
        repeat: true
        property int attempts: 0
        onTriggered: {
            try {
                const account = Dashboard.DashboardConnectionManager;
                if (!fixture.browserStateReady(account.codeVerifierForBrowserLogin, account.stateForBrowserLogin)) {
                    if (++attempts < 30) return;
                    throw "login_focus_did_not_initialize_state";
                }
                const opened = fixture.clickBrowserLogin(applicationWindow);
                if (!fixture.validOpenedAuth(opened, account.codeVerifierForBrowserLogin, account.stateForBrowserLogin))
                    throw "original_browser_login_button";
                Qt.exit(0);
            } catch (error) {
                console.error(JSON.stringify({event:"test_failure",case:"external_urls_login",
                    code:typeof error === "string" ? error : "qml_exception"}));
                Qt.exit(1);
            }
        }
    }
}
