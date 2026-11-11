import QtQml
import LibPreForm 1.0 as PreForm
import NativeFileOpenFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property FileOpenFixture fixture: FileOpenFixture {}
    readonly property var cache: PreForm.PreFormFileOpenEventCache
    property int added: 0
    property int changed: 0
    property int login: 0
    property int phase: 0
    function verify(ok, code) { if (!ok) throw code; }
    function same(a, b, code) { verify(JSON.stringify(a) === JSON.stringify(b), code); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure", case:"file_open", phase:phase,
            code:typeof error === "string" ? error : "qml_exception", line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            verify(cache === fixture.singleton() && !cache.haveFileUrls && String(cache.getLoginUrl()) === "", "initial_cache");
            cache.addedFileUrl.connect(function() { ++added; });
            cache.haveFileUrlsChanged.connect(function() { ++changed; });
            cache.hasNewLoginUrl.connect(function() { ++login; });
            cache.addFileUrl("file:///tmp/one.stl");
            cache.addFileUrl("file:///tmp/one.stl");
            verify(fixture.sendFileEvent("file:///tmp/two.stl"), "native_file_event");
            verify(cache.haveFileUrls && added === 0 && changed === 0, "deferred_notifications");
            verify(fixture.sendFileEvent("preform://login?code=opaque&state=first") && login === 1, "immediate_native_login");
            cache.addFileUrl("preform://login?code=opaque&state=second");
            verify(login === 2 && cache.haveFileUrls && String(cache.getLoginUrl()) === "preform://login?code=opaque&state=second", "latest_login_preserved");
            settle.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 700
        onTriggered: {
            try {
                if (check.phase === 0) {
                    verify(check.added === 1 && check.changed === 1 && check.login === 2, "coalesced_file_notifications");
                    same(Array.from(check.cache.popFileUrls(), String), ["file:///tmp/one.stl", "file:///tmp/one.stl", "file:///tmp/two.stl"], "ordered_urls_with_duplicates");
                    verify(!check.cache.haveFileUrls && check.changed === 1, "pop_updates_before_notify");
                    same(Array.from(check.cache.popFileUrls(), String), [], "empty_pop");
                    verify(String(check.cache.getLoginUrl()) === "preform://login?code=opaque&state=second", "pop_preserves_login");
                    check.phase = 1;
                    start();
                } else {
                    verify(check.changed === 2 && check.added === 1 && !check.cache.haveFileUrls, "coalesced_pop_notification");
                    check.cache.addFileUrl("file:///tmp/with%20space.stl");
                    same(check.fixture.popTyped(check.cache), ["file:///tmp/with%20space.stl"], "native_typed_result");
                    check.cache.addFileUrl("file:///tmp/discard.stl");
                    verify(check.fixture.popWithoutResult(check.cache) && !check.cache.haveFileUrls, "discarded_result_still_pops");
                    const args = Qt.application.arguments;
                    const root = args[args.indexOf("--test-root") + 1];
                    verify(check.fixture.save(check.cache, root + "contract.json"), "save_contract");
                    verify(check.fixture.saveStartupAsset(root + "resin.svg"), "save_launch_asset");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
}
