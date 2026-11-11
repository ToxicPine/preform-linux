import QtQml
import UI 1.0 as UI
import LibPreForm.Native 1.0 as Native
import NativeVolumeMenuFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property UI.BuildVolumeMenuController menu: UI.BuildVolumeMenuController {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property VolumeMenuFixture fixture: VolumeMenuFixture {}
    property var events: []
    property var renames: []
    readonly property Connections changes: Connections {
        target: check.menu
        function onProjectInfoProviderChanged() { check.events.push("provider"); }
        function onBuildVolumeIndexChanged() { check.events.push("index"); }
        function onIsActiveChanged() { check.events.push("active"); }
        function onBuildVolumeNameChanged() { check.events.push("name"); }
        function onRenameRequested(index) { check.renames.push(index); }
    }
    function verify(ok, code) { if (!ok) throw code; }
    function sequence(expected, code) {
        verify(events.join(",") === expected, code);
        events = [];
    }
    function nativeState(code) {
        const info = Native.ProjectInfo;
        const valid = menu.buildVolumeIndex >= 0 && menu.buildVolumeIndex < info.buildVolumeCount;
        verify(menu.isActive === (valid && menu.buildVolumeIndex === info.activeBuildVolumeIndex), code + "_active");
        if (!valid) verify(menu.buildVolumeName === "", code + "_invalid_name");
        if (menu.isActive) verify(menu.buildVolumeName === info.activeBuildVolumeDisplayName, code + "_display_name");
    }
    onTriggered: {
        try {
            const info = Native.ProjectInfo;
            const history = Native.CommandHistory;
            verify(menu.projectInfoProvider === null && menu.buildVolumeIndex === -1
                && !menu.isActive && menu.buildVolumeName === "", "defaults");
            menu.rename();
            verify(renames.join(",") === "-1", "invalid_rename");
            menu.projectInfoProvider = info;
            sequence("provider", "provider_without_index");
            menu.buildVolumeIndex = 0;
            sequence("active,name,index", "derived_before_index");
            nativeState("initial");
            verify(menu.buildVolumeName.length > 0, "generated_volume_name");
            menu.projectInfoProvider = info;
            menu.buildVolumeIndex = 0;
            sequence("", "equal_inputs_silent");
            menu.projectInfoProvider = null;
            sequence("active,name,provider", "derived_before_provider");
            commands.renameBuildVolume(0, "Detached α");
            sequence("", "disconnected_provider");
            menu.projectInfoProvider = info;
            sequence("active,name,provider", "reattach_provider");
            verify(menu.buildVolumeName === "Detached α", "reattach_name");
            verify(commands.duplicateBuildVolume(0) === 1 && info.buildVolumeCount === 2, "duplicate");
            commands.switchToBuildVolume(0);
            events = [];
            menu.buildVolumeIndex = 1;
            nativeState("secondary");
            events = [];
            commands.renameBuildVolume(1, "Secondary β");
            sequence("name", "rename_inactive");
            verify(menu.buildVolumeName === "Secondary β", "secondary_name");
            commands.renameBuildVolume(0, "Unrelated γ");
            sequence("", "unrelated_volume");
            commands.switchToBuildVolume(1);
            sequence("active", "switch_active");
            nativeState("switched");
            menu.rename();
            verify(renames.join(",") === "-1,1", "rename_index");
            commands.removeBuildVolume(1);
            nativeState("removed");
            verify(menu.buildVolumeIndex === 1, "invalid_index_retained");
            history.undo();
            nativeState("undo_remove");
            verify(menu.buildVolumeName === "Secondary β", "restored_name");
            history.redo();
            nativeState("redo_remove");
            history.undo();
            commands.switchToBuildVolume(1);
            nativeState("restored");
            events = [];
            menu.buildVolumeIndex = -20;
            sequence("active,name,index", "negative_index");
            nativeState("negative");
            menu.rename();
            verify(renames.join(",") === "-1,1,-20", "negative_rename");
            menu.buildVolumeIndex = 500;
            sequence("index", "past_end_index");
            nativeState("past_end");
            const args = Qt.application.arguments;
            const root = args[args.indexOf("--test-root") + 1];
            verify(fixture.save(menu, root + "contract.json"), "contract_write");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event:"test_failure",case:"project_volume_menu",
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
