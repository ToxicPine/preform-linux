import QtQml
import Common 1.0 as Common
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectTasks tasks: Native.ProjectTasks {}
    property QtObject titleTracker

    function verify(condition, code) { if (!condition) throw code; }
    function rename(name) {
        tasks.setProjectName(name);
        Native.ProjectInfo.projectNameChanged();
    }
    onTriggered: {
        try {
            const settings = Common.ProductSettings;
            verify(settings.extraTitleString() === "" && !settings.shouldShowBuildInfo()
                && settings.isWhatsNewEnabled() && !settings.shouldShowBetaWarning()
                && settings.productBaseString() === "release"
                && settings.productString() === "release-external", "original_release_settings");
            verify(Qt.application.name === "Morpfer" && Qt.application.displayName === "Morpfer",
                "desktop_application_identity");
            const component = Qt.createComponent("qrc:/lib/UI/qml/UI/Trackers/ApplicationTitleTracker.qml");
            verify(component.status === Component.Ready, "original_title_component_ready");
            titleTracker = component.createObject(check);
            verify(titleTracker, "original_title_created");
            Lib.AppState.projectModifiedTracker.startProjectTracking();
            rename("Part λ");
            verify(titleTracker.applicationTitle === "Part λ - Morpfer", "unsaved_project_title");
            Lib.AppState.projectModifiedTracker.projectUrl = "file:///tmp/part.form";
            verify(titleTracker.applicationTitle === "Part λ.form - Morpfer", "saved_project_title");
            rename("0123456789".repeat(6));
            verify(titleTracker.applicationTitle === "0123456789012345678901234567890123456789012345…3456789.form - Morpfer",
                "long_project_title");
            Lib.AppState.projectModifiedTracker.resetProjectUrl();
            rename("New project");
            verify(titleTracker.applicationTitle === "New project - Morpfer", "title_remains_reactive");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "product_settings",
                code: typeof error === "string" ? error : "qml_exception",
                title: titleTracker ? titleTracker.applicationTitle : null,
                line: typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
