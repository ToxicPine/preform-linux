import QtQuick
import UI.Base as Base
import NativeShortcutFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property ShortcutFixture fixture: ShortcutFixture {}
    function verify(ok, code) { if (!ok) throw code; }
    function same(actual, expected, code) { verify(JSON.stringify(actual) === JSON.stringify(expected), code); }
    onTriggered: {
        try {
            const keys = Base.ShortcutTranslator;
            verify(keys === fixture.singleton(), "singleton_identity");
            verify(fixture.standardKeysMatch(keys), "native_standard_key_bindings");
            verify(fixture.unsupportedTypesEmpty(keys), "unsupported_variant_types");
            for (const input of [null, undefined, 0, -1, 71, 0x04000041]) {
                verify(keys.nativeText(input) === "", "invalid_input_empty");
                same(keys.nativeKeyTokens(input), [], "invalid_input_no_tokens");
            }
            for (const input of ["Ctrl+A", "Ctrl+Shift+S", "Alt+Left", "F12", "Tab", "", "+", "Ctrl++", "Ctrl+K, Ctrl+C"])
                verify(keys.nativeText(input) === fixture.nativeText(input), "native_sequence_text");
            same(keys.nativeKeyTokens(StandardKey.Copy), ["Ctrl", "C"], "standard_key_tokens");
            same(keys.nativeKeyTokens("Ctrl+Shift+S"), ["Ctrl", "Shift", "S"], "modifier_tokens");
            same(keys.nativeKeyTokens("Ctrl++"), ["Ctrl", "+"], "literal_plus_with_modifier");
            same(keys.nativeKeyTokens("+"), ["+"], "literal_plus");
            same(keys.nativeKeyTokens("Ctrl+K, Ctrl+C"), ["Ctrl", "K, Ctrl", "C"], "original_chord_tokens");
            same(keys.nativeKeyTokens("F12"), ["F12"], "single_key_token");
            const labels = {Ctrl:"keyboard modifier", Shift:"keyboard modifier", Alt:"keyboard modifier", Meta:"keyboard modifier",
                Up:"up arrow key", Right:"right arrow key", Left:"left arrow key", Down:"down arrow key"};
            for (const name of Object.keys(labels)) verify(keys.printableKey(name) === name, "linux_key_labels");
            verify(fixture.installTranslator(), "translator_install");
            for (const name of Object.keys(labels)) verify(keys.printableKey(name) === name + "|" + labels[name], "translated_key_context");
            for (const key of ["A", "F12", "ctrl", "Tab", "", "⇧"])
                verify(keys.printableKey(key) === key, "unmapped_keys_preserved");
            const args = Qt.application.arguments;
            verify(fixture.save(keys, args[args.indexOf("--test-root") + 1] + "contract.json"), "save_contract");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event:"test_failure", case:"shortcut_translator",
                code:typeof error === "string" ? error : "qml_exception", line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
