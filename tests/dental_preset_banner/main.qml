import QtQuick
import QtQuick.Window
import Core.UI 1.0 as Core
import NativeBannerFixture 1.0 as Fixtures

Window {
    id: check
    width: 1500
    height: 220
    visible: true
    readonly property Fixtures.BannerFixture fixture: Fixtures.BannerFixture {}
    property string phase: "load"
    Loader {
        id: view
        anchors.top: parent.top
        width: parent.width
        source: "qrc:/lib/UI/qml/UI/DentalPresets/DentalPresetModalBanner.qml"
        onLoaded: ready.start()
    }
    Timer { id: ready; interval: 150; onTriggered: exercise() }
    function mode() { const args=Qt.application.arguments; return args[args.indexOf("--mode")+1]; }
    function verify(condition,code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"dental_preset_banner_view",code:typeof error === "string" ? error : "qml_exception",phase,mode:mode(),opened:fixture.opened.map(String),line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function find(item,predicate) {
        if (predicate(item)) return item;
        if (item.children) for (const child of item.children) { const found=find(child,predicate); if (found) return found; }
        return null;
    }
    function click(item) {
        verify(item && item.width>0 && item.height>0,"click_target_has_geometry");
        const position=item.mapToItem(null,item.width/2,item.height/2);
        verify(fixture.click(check,position.x,position.y),"pointer_event_delivered");
    }
    function exercise() {
        try {
            verify(view.status === Loader.Ready && view.item,"original_banner_loaded");
            if (mode() === "hidden") {
                verify(!view.item.visible,"original_banner_stays_hidden_after_restart");
                Qt.exit(0); return;
            }
            verify(view.item.visible,"original_banner_visible");
            phase="urls";
            verify(Core.PreFormURLs.addSourceFlags("https://example.invalid/p?a=one&b=two#part")
                === "https://example.invalid/p?a=one&b=two&utm_source=preform#part","source_flag_preserves_query_and_fragment");
            verify(Core.PreFormURLs.addSourceFlags("https://example.invalid/?utm_source=old")
                === "https://example.invalid/?utm_source=old&utm_source=preform","source_flag_appends_existing_key");
            click(find(view.item,item=>item.text === "Learn more."));
            verify(fixture.opened.length === 1 && String(fixture.opened[0])
                === "https://formlabs.com/dental-workspace/?utm_source=preform","original_learn_more_routes_through_qt");
            phase="close";
            const checkbox=find(view.item,item=>item.objectName === "_dentalWorkspaceBannerCheckBox");
            verify(checkbox && !checkbox.checked,"never_again_default_unchecked");
            if (mode() === "never") click(checkbox);
            verify(checkbox.checked === (mode() === "never"),"original_checkbox_roundtrip");
            click(find(view.item,item=>item.text === "X"));
            verify(!view.item.visible,"original_close_hides_banner");
            Qt.exit(0);
        } catch(error) { fail(error); }
    }
}
