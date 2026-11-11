import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import LibPreForm 1.0 as PreForm
import NativeUiPreferencesFixture 1.0

Window {
    id: check
    width: 1200
    height: 900
    visible: true
    readonly property var applicationWindow: check
    readonly property UiPreferencesFixture fixture: UiPreferencesFixture {}
    property var dialog
    property int accepted: 0
    property int rejected: 0
    property int restartNeeded: 0
    function verify(condition, code) { if (!condition) throw code; }
    function control(name) {
        const item = fixture.namedControl(dialog, name);
        verify(item !== null, "dialog_control_missing");
        return item;
    }
    function fail(error) {
        fixture.fail(typeof error === "string" ? error : "qml_exception");
        Qt.exit(1);
    }
    function clickFooter(text) {
        const buttons = Array.from(dialog.rightFooterButtons).filter(button => button.text === text);
        verify(buttons.length === 1, "dialog_footer_button");
        buttons[0].clicked();
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const component = Qt.createComponent("qrc:/qt/qml/UI/Settings/SettingsDialog.qml", Component.PreferSynchronous);
            verify(component.status === Component.Ready, "original_dialog_not_ready");
            dialog = component.createObject(contentItem, {enabled: true, allActions: {}, currentlySelectedPrinter: null, width: 1100, height: 850});
            verify(dialog !== null, "original_dialog_creation_failed");
            dialog.accepted.connect(() => accepted++);
            dialog.rejected.connect(() => rejected++);
            dialog.acceptedButRestartNeeded.connect(() => restartNeeded++);
            dialog.activateSettingsDialog("graphics");
            Qt.callLater(exercise);
        } catch (error) { fail(error); }
    })
    function exercise() {
        try {
            const p = UI.UiPreferencesRegistry;
            const detail = control("_dynamicDetailLevelSlider");
            const rendering = control("_dynamicSceneRenderingSwitch");
            const chordal = control("_chordalToleranceSetting");
            const angle = control("_angleToleranceSetting");
            const language = control("_languageComboBox");
            verify(detail.value === p.dynamicDetailLevel && rendering.checked === p.dynamicSceneRenderingEnabled,
                "dialog_graphics_initial_values");
            verify(language.model.length === 8 && language.model[language.currentIndex].value === "en",
                "dialog_language_initial_value");
            const initialDetail = p.dynamicDetailLevel;
            const initialRendering = p.dynamicSceneRenderingEnabled;
            detail.value = 3;
            rendering.checked = !initialRendering;
            chordal.value = 15;
            angle.value = 10;
            language.currentIndex = 0;
            verify(p.dynamicDetailLevel === initialDetail && p.chordalToleranceUm === 10
                && PreForm.PreFormLanguageSettings.qml_getDefaultLanguageCode() === "en", "dialog_pending_changes");
            clickFooter("Cancel");
            verify(rejected === 1 && accepted === 0 && restartNeeded === 0, "dialog_cancel_signal");
            verify(detail.value === initialDetail, "dialog_cancel_resets_detail");
            verify(rendering.checked === initialRendering, "dialog_cancel_resets_rendering");
            verify(chordal.value === 10 && angle.value === 5, "dialog_cancel_resets_tolerances");
            verify(language.currentIndex === 1, "dialog_cancel_resets_language");
            detail.value = 2;
            rendering.checked = !initialRendering;
            chordal.value = 15;
            angle.value = 10;
            clickFooter("Apply");
            verify(accepted === 1 && rejected === 1 && restartNeeded === 0, "dialog_apply_signal");
            verify(p.dynamicDetailLevel === 2 && p.dynamicSceneRenderingEnabled === !initialRendering
                && p.chordalToleranceUm === 15 && p.angleToleranceDeg === 10,
                "dialog_apply_commits_preferences");
            verify(PreForm.AppState.autoSaveManager.enabled === p.autoSaveEnabled, "dialog_autosave_state");
            language.currentIndex = 0;
            clickFooter("Apply");
            verify(restartNeeded === 1 && accepted === 1
                && PreForm.PreFormLanguageSettings.qml_getDefaultLanguageCode() === "de", "dialog_language_restart_signal");
            verify(qsTranslate("SettingsDialog", "Apply") === "Apply", "dialog_language_deferred");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    Timer {
        running: true
        interval: 15000
        onTriggered: check.fail("dialog_timeout")
    }
}
