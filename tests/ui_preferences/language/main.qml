import QtQml
import LibPreForm 1.0 as PreForm
import NativeUiPreferencesFixture 1.0

Timer {
    running: true
    interval: 1
    readonly property UiPreferencesFixture fixture: UiPreferencesFixture {}
    function verify(condition, code) { if (!condition) throw code; }
    function argument(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf(name) + 1];
    }
    onTriggered: {
        try {
            const settings = PreForm.PreFormLanguageSettings;
            verify(fixture.saveLanguage(settings, argument("--contract")), "language_contract_saved");
            const languages = settings.qml_getSupportedLanguages();
            const codes = ["de", "en", "es", "fr", "it", "ja", "zh", "zh-Hant"];
            const labels = ["Deutsch", "English", "Español", "Français", "Italiano", "日本語", "简体中文", "繁體中文"];
            verify(languages.length === codes.length, "language_count");
            for (let i = 0; i < codes.length; i++) {
                verify(languages[i].value === codes[i] && languages[i].text === labels[i]
                    && languages[i].enabled === "true", "language_selector_record");
            }
            const expected = argument("--expected-language");
            verify(settings.qml_getDefaultLanguageCode() === expected, "default_language");
            const translated = qsTranslate("SettingsDialog", "Apply");
            verify((translated === "Apply") === (expected === "en"), "startup_translation");
            if (argument("--mode") === "write-language") {
                settings.qml_setUserPreferredLanguage("unsupported");
                verify(settings.qml_getDefaultLanguageCode() === expected, "invalid_language_ignored");
                settings.qml_setUserPreferredLanguage("de");
                verify(settings.qml_getDefaultLanguageCode() === "de", "language_preference_updated");
                verify(qsTranslate("SettingsDialog", "Apply") === translated, "translation_requires_restart");
            }
            Qt.exit(0);
        } catch (error) {
            fixture.fail(typeof error === "string" ? error : "qml_exception");
            Qt.exit(1);
        }
    }
}
