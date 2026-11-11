import QtQml

QtObject {
    property var saved
    Component.onCompleted: saved = tabs[0]
    readonly property bool initialValues: tabs.length === 6
        && tabs[0].title === "My Settings" && tabs[0].loggingName === "My Settings"
        && tabs[0].source === 1 && !tabs[0].isConfigurableSourceDir
        && tabs[1].title === "Formlabs Settings" && tabs[1].loggingName === "Formlabs Settings"
        && tabs[1].source === 0 && !tabs[1].isConfigurableSourceDir
        && tabs[2].title === "editor-source-tabs-λ" && tabs[2].loggingName === "Configurable Source Dir"
        && tabs[2].source === 1 && tabs[2].isConfigurableSourceDir
    readonly property bool valueEquality: tabs.length === 6 && tabs[0].qml_equals(tabs[0])
        && !tabs[0].qml_equals(tabs[1]) && !tabs[0].qml_equals(tabs[2])
        && tabs[2].qml_equals(tabs[3]) && !tabs[2].qml_equals(tabs[4])
        && !tabs[2].qml_equals(tabs[5])
        && !tabs[0].qml_equals(null) && !tabs[0].qml_equals({title: "My Settings"})
    readonly property bool copiedValueSurvives: saved && saved.title === "My Settings"
        && saved.source === 1 && saved.qml_equals(saved)
    readonly property bool immutable: {
        if (tabs.length === 0) return true;
        try { tabs[0].title = "Changed"; } catch (error) {}
        return tabs[0].title === "My Settings";
    }
}
