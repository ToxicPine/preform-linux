import QtQml
import Core.UI 1.0 as CoreUI
import DashboardConnectionManager 1.0 as Dashboard
import SLog 1.0 as SLog
import NativeUrlsFixture 1.0

Timer {
    interval: 1
    running: true
    readonly property UrlsFixture fixture: UrlsFixture {}
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            const urls = fixture.singleton();
            verify(urls, "singleton");
            verify(fixture.typedCalls(urls), "typed_url_dispatch");
            verify(fixture.binaryAuth(urls), "binary_pkce");
            const verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
            verify(CoreUI.PreFormURLs.authURLWithChallenge(verifier, "rfc7636") ===
                "https://dashboard.formlabs.com/#auth?source=pf&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&state=rfc7636", "pkce_vector");
            verify(fixture.validAuth(CoreUI.PreFormURLs.authURLWithChallenge("", "a & b=+%#/?"), "", "a & b=+%#/?"), "empty_verifier_encoding");
            const account = Dashboard.DashboardConnectionManager;
            account.qml_initializeStateForBrowserLogin();
            verify(fixture.validAuth(CoreUI.PreFormURLs.authURLWithChallenge(account.codeVerifierForBrowserLogin, account.stateForBrowserLogin),
                account.codeVerifierForBrowserLogin, account.stateForBrowserLogin), "sdk_browser_login_state");
            const session = SLog.SLog.getSessionId();
            const computer = SLog.SLog.getComputerId();
            const printer = "Form 4 + Form 4L";
            const version = "3.64.2 & release";
            for (const workspace of [0, 1, 99]) {
                for (const email of ["", "person+test@example.invalid"]) {
                    verify(fixture.validFeedback(CoreUI.PreFormURLs.getFeedbackURL(workspace, email, printer, version),
                        session, computer, workspace, email, printer, version), "feedback_parameters");
                }
            }
            const args = Qt.application.arguments;
            verify(fixture.save(urls, args[args.indexOf("--test-root") + 1]), "contract_write");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"external_urls",
                code:typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
