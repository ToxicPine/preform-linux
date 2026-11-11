import QtQml
import LibPreForm 1.0 as PreForm
import NativeViewPreferencesFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property ViewPreferencesFixture fixture: ViewPreferencesFixture {}
    function verify(ok, code) { if (!ok) throw code; }
    onTriggered: {
        try {
            const preferences = PreForm.PreferencesRegistry;
            verify(preferences === fixture.singleton(), "singleton_identity");
            const fields = [
                ["showSidePanel", "setShowSidePanel", "getShowSidePanel"],
                ["showPrintDetailsOverlay", "togglePrintDetailsLocation", "getShowPrintDetailsOverlay"],
                ["showSeamline", "setShowSeamline", "getShowSeamline"],
                ["manipulatorShowScale", "setManipulatorShowScale", "getManipulatorShowScale"],
                ["manipulatorShowOrientation", "setManipulatorShowOrientation", "getManipulatorShowOrientation"],
                ["manipulatorShowTranslation", "setManipulatorShowTranslation", "getManipulatorShowTranslation"],
                ["enableJobLabel", "setEnableJobLabel", "getEnableJobLabel"],
                ["showBuildVolumeList", "setShowBuildVolumeList", "getShowBuildVolumeList"],
                ["showBuildVolumeOverlay", "setShowBuildVolumeOverlay", "getShowBuildVolumeOverlay"]
            ];
            const args = Qt.application.arguments;
            const write = args[args.indexOf("--mode") + 1] === "write";
            let notifications = 0;
            for (const field of fields) {
                const name = field[0];
                verify(preferences[name] === write && preferences[field[2]]() === write, "default_or_persisted_value_" + name);
                if (!write) continue;
                let count = 0;
                preferences[name + "Changed"].connect(function() {
                    ++count; ++notifications;
                    verify(preferences[name] === preferences[field[2]]() && preferences[name] === fixture.stored(name), "publish_after_write");
                });
                const before = notifications;
                preferences[name] = true;
                verify(count === 0, "equal_default_silent");
                preferences[name] = false;
                verify(count === 1 && preferences[name] === false, "property_write");
                preferences[name] = false;
                verify(count === 1, "equal_write_silent");
                if (name === "showPrintDetailsOverlay") {
                    preferences[field[1]]();
                    verify(count === 2 && preferences[name] === true, "overlay_toggle_on");
                    preferences[field[1]]();
                } else {
                    preferences[field[1]](true);
                    verify(count === 2 && preferences[name] === true, "setter_write");
                    preferences[field[1]](true);
                    verify(count === 2, "equal_setter_silent");
                    preferences[field[1]](false);
                }
                verify(count === 3 && preferences[name] === false && notifications === before + 3, "isolated_field_notifications");
            }
            verify(fixture.save(preferences, args[args.indexOf("--test-root") + 1] + "contract.json"), "save_contract");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event:"test_failure", case:"view_preferences",
                code:typeof error === "string" ? error : "qml_exception", line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
