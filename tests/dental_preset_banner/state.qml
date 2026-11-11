import QtQuick
import LibPreForm.Native 1.0 as Native
import NativeBannerFixture 1.0 as Fixtures

Item {
    id: check
    readonly property Fixtures.BannerFixture fixture: Fixtures.BannerFixture {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property var first: factory.dentalPresetBanner()
    readonly property var second: factory.dentalPresetBanner()
    property int changes: 0
    property var observed: []
    function verify(condition,code) { if (!condition) throw code; }
    function mode() { const args=Qt.application.arguments; return args[args.indexOf("--mode")+1]; }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            if (mode() === "persisted") {
                verify(!first.visible && !second.visible,"persistent_dismissal_survives_restart");
                first.visible=true;
                verify(!first.visible,"transient_true_does_not_override_persistent_false");
                Qt.exit(0); return;
            }
            const args=Qt.application.arguments;
            verify(fixture.save(first,args[args.indexOf("--test-root")+1]+"banner.json"),"qt_contract_saved");
            verify(first.visible && second.visible,"defaults_are_visible");
            first.visibleChanged.connect(()=>{ ++changes; observed.push(first.visible); });
            first.visible=true;
            first.visible=true;
            verify(changes === 2 && observed.every(value=>value),"repeated_setters_notify");
            first.visible=false;
            verify(changes === 3 && !first.visible,"transient_setter_hides");
            first.qml_close(false);
            verify(changes === 4 && !first.visible && second.visible,"close_always_notifies_without_persisting");
            first.visible=true;
            verify(changes === 5 && first.visible,"transient_close_can_be_reopened");
            first.qml_close(false);
            const fresh=factory.dentalPresetBanner();
            verify(fresh.visible && second.visible,"ordinary_close_is_instance_local");
            first.qml_close(true);
            verify(changes === 7 && !first.visible && !second.visible && !fresh.visible,"never_again_is_shared_in_store");
            first.visible=true;
            verify(changes === 8 && !first.visible,"persisted_false_wins_over_setter");
            first.qml_close(true);
            verify(changes === 9 && !first.visible,"repeated_persistent_close_notifies");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"dental_preset_banner",code:typeof error === "string" ? error : "qml_exception",mode:mode(),changes,observed,line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    });
}
