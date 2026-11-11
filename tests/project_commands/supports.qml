import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task

Window {
    id: check
    visible: true
    width: 320
    height: 240
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property var commands: Native.ProjectCommands
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property var task
    property string phase: "load"
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure", case:"project_commands_supports", phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            supported:info.scene.haveSupportsModelIds.length}));
        Qt.exit(1);
    }
    function execute() {
        phase = "delete";
        verify(info.scene.modelCount === 2 && info.scene.haveSupportsModelIds.length === 2, "supported_fixture");
        history.clear();
        commands.deleteSupportsFromAlgoModels();
        verify(info.scene.haveSupportsModelIds.length === 0 && history.canUndo, "delete_supports");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 2, "delete_supports_undo");
        phase = "mutate";
        const id = String(info.scene.haveSupportsModelIds[0]);
        const supports = info.scene.qml_modelIdToModel(id).supports;
        const contacts = supports.numContactLocations();
        const profile = info.activePrintSetting;
        const replacements = {};
        replacements[id] = null;
        commands.changeActivePrintSettingWithSupportsMutated(profile, replacements);
        verify(info.scene.haveSupportsModelIds.length === 1, "mutate_null_clears_one");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 2, "mutate_clear_undo");
        history.redo();
        replacements[id] = supports;
        commands.changeActivePrintSettingWithSupportsMutated(profile, replacements);
        verify(info.scene.haveSupportsModelIds.length === 2
            && info.scene.qml_modelIdToModel(id).supports.numContactLocations() === contacts,
            "mutate_retained_support_snapshot");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 1, "mutate_restore_undo");
        history.redo();
        phase = "clipboard";
        commands.oneOff_setSelectedModels([id]);
        commands.copySelectedModels();
        commands.changeActivePrintSettingWithSupportsCleared(profile);
        verify(info.scene.haveSupportsModelIds.length === 0, "profile_clear_supports");
        commands.pasteSupports();
        verify(info.scene.haveSupportsModelIds.length === 1
            && info.scene.qml_modelIdToModel(id).supports.numContactLocations() === contacts,
            "paste_supports");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 0, "paste_supports_undo");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 2, "profile_clear_undo");
        phase = "profile";
        const changed = resolver.resolve({machine_type_id:"FORM-4-0", required_capabilities:[],
            versioned_material_code:"FLGPBK05", layer_thickness_mm:0.05});
        verify(changed && changed.layerThicknessAsDouble !== profile.layerThicknessAsDouble, "changed_profile_fixture");
        commands.changeActivePrintSettingWithSupportsCleared(changed);
        verify(info.scene.haveSupportsModelIds.length === 0 && info.activePrintSetting.qml_equalTo(changed),
            "changed_profile_clears_supports");
        history.undo();
        verify(info.scene.haveSupportsModelIds.length === 2 && info.activePrintSetting.qml_equalTo(profile),
            "changed_profile_and_supports_undo");
        Qt.exit(0);
    }
    readonly property Timer startup: Timer {
        interval: 100
        running: true
        onTriggered: {
            try {
                const args = Qt.application.arguments;
                task = loader.createTask(args[args.indexOf("--supported-url") + 1]);
                task.returning.connect(function(status) {
                    try {
                        verify(status === Task.I_Task.Succeeded && loader.applyResult(), "native_load");
                        execute();
                    } catch(error) { fail(error); }
                });
                task.start();
            } catch(error) { fail(error); }
        }
    }
}
