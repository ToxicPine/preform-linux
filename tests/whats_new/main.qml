import QtQml
import LibPreForm 1.0 as Lib
import NativeAnnouncementFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property AnnouncementFixture fixture: AnnouncementFixture {}
    function argument(name) { const args=Qt.application.arguments;return args[args.indexOf(name)+1]; }
    function verify(value, code) { if (!value) throw code; }
    onTriggered: {
        try {
            const registry=Lib.WhatsNewRegistry;
            verify(registry.shouldShowNewInPreFormDialog()===(argument("--expected-show")==="true"),"announcement_visibility");
            registry.setNeverShowAgain();
            verify(!registry.shouldShowNewInPreFormDialog(),"announcement_not_dismissed");
            registry.setNeverShowAgain();
            verify(!registry.shouldShowNewInPreFormDialog(),"announcement_dismissal_not_idempotent");
            verify(fixture.save(registry,argument("--contract-url")),"contract_write");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"whats_new",code:typeof error==="string"?error:"qml_exception",line:typeof error==="string"?0:error.lineNumber}));
            Qt.exit(1);
        }
    }
}
