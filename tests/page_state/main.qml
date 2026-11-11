import QtQml
import LibPreForm 1.0 as LibPreForm

Timer {
    id: check
    running: true
    interval: 1
    readonly property var manager: LibPreForm.AppState.pageStateManager
    readonly property int current: manager.currentState
    property int changes: 0
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            verify(LibPreForm.PageState.Home === 0 && LibPreForm.PageState.Login === 1
                && LibPreForm.PageState.Dashboard === 2 && LibPreForm.PageState.JobSetup === 3
                && LibPreForm.PageState.PrintSettingsEditor === 4, "enum_values");
            verify(manager.initialState === LibPreForm.PageState.Login
                && current === LibPreForm.PageState.Login, "initial_login");
            manager.currentStateChanged.connect(function() { changes++; });
            manager.qml_requestHome();
            verify(current === LibPreForm.PageState.Home && changes === 1, "home_binding");
            manager.qml_requestHome();
            verify(changes === 1, "home_noop");
            manager.qml_requestDashboard();
            verify(current === LibPreForm.PageState.Login && changes === 2, "dashboard_requires_login");
            manager.qml_requestLogin();
            verify(changes === 2, "login_noop");
            verify(manager.initialState === LibPreForm.PageState.Login, "constant_initial_state");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "page_state",
                code: typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
