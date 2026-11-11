import QtQuick
import Common 1.0 as Common
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import NativeDeferredInitFixture 1.0

Item {
    id: check
    readonly property DeferredInitFixture fixture: DeferredInitFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property int ticks: 0
    property int phase: 0
    function argument(name) { const a = Qt.application.arguments; return a[a.indexOf(name) + 1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "deferred_init", phase: phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: {
        try {
            const directory = Common.Paths.dataSubdirectory("Prints/");
            verify(fixture.prepare(directory, argument("--test-root")), "isolated_cache_fixture");
            Lib.AppState.qml_completeDeferredInit();
            verify(fixture.verify(), "cache_retention_and_links");
            Lib.AppState.qml_completeDeferredInit();
            verify(fixture.verify(), "repeat_startup");
            phase = 1;
        } catch (error) { fail(error); }
    }
    readonly property Timer progress: Timer {
        interval: 10; running: true; repeat: true
        onTriggered: {
            if (check.phase !== 1) return;
            if (argument("--phase") === "close") { Qt.exit(0); return; }
            if (++check.ticks < 2) return;
            try {
                const profile = check.resolver.resolve({machine_type_id: "FORM-4-0", required_capabilities: [],
                    versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1}, "DEFAULT");
                verify(profile !== null && resolver.error.length === 0, "material_profiles_available");
                verify(fixture.verify(), "cache_after_material_loading");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer {
        interval: 120000; running: true; onTriggered: check.fail("deadline")
    }
}
