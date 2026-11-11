import QtQuick
import LibPreForm.Native 1.0 as Native
import LibPreForm 1.0 as LibPreForm
import NativeProjectCommandsFixture 1.0
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property ProjectCommandsFixture fixture: ProjectCommandsFixture {}
    readonly property Native.ModelLoader mesh: Native.ModelLoader {}
    readonly property var commands: Native.ProjectCommands
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property LibPreForm.FlyoutTranslateController observer: LibPreForm.FlyoutTranslateController {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    property var task
    property string phase: "load"
    property var observed
    function verify(condition, code) { if (!condition) throw code; }
    function command(name, args) {
        phase = name;
        commands[name].apply(commands, args || []);
    }
    function model() { return info.scene.qml_modelIdToModel(info.scene.modelIds[0]); }
    function near(actual, expected) { return Math.abs(actual - expected) < 0.0001; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_commands",phase:phase,
            code:typeof error === "string" ? error : "qml_exception",line:typeof error === "string" ? 0 : error.lineNumber || 0, observed:observed}));
        Qt.exit(1);
    }
    function verifyMutations() {
        verify(info.scene.modelCount === 1 && fixture.rejectsInvalid(history, info), "native_initial_scene");
        command("oneOff_selectAllModels");
        verify(info.scene.selectedModelCount === 1, "select_all");
        history.clear();
        const originalScale = model().pose.scaleToMM;
        command("scaleSelectedModels", [2]);
        verify(near(model().pose.scaleToMM, originalScale * 2) && history.canUndo, "scale_uses_history");
        history.undo();
        verify(near(model().pose.scaleToMM, originalScale), "scale_undo");
        history.redo();
        verify(near(model().pose.scaleToMM, originalScale * 2), "scale_redo");
        command("setScaleForSelectedModels", [0.5]);
        verify(near(model().pose.scaleToMM, 0.5), "absolute_scale");
        history.undo();
        const wasMirrored = model().pose.isMirrored();
        command("mirrorSelectedModels");
        verify(model().pose.isMirrored() !== wasMirrored, "mirror_selected");
        history.undo();
        verify(model().pose.isMirrored() === wasMirrored, "mirror_undo");
        command("setModelDisplayNames", [[info.scene.modelIds[0]], "Native commands λ"]);
        verify(model().displayName === "Native commands λ", "rename_selected");
        history.undo();
        verify(model().displayName !== "Native commands λ", "rename_undo");
        observer.scene = info.scene;
        const before = [observer.selectionCentroid.x, observer.selectionCentroid.y, observer.selectionCentroid.z];
        command("translateSelectedModels", [Qt.vector3d(1, 2, 0)]);
        observer.scene = info.scene;
        const after = [observer.selectionCentroid.x, observer.selectionCentroid.y, observer.selectionCentroid.z];
        observed = {before:before, after:after};
        verify(near(after[0], before[0] + 1) && near(after[1], before[1] + 2)
            && near(after[2], before[2]), "translate_selected");
        history.undo();
        observer.scene = info.scene;
        verify(near(observer.selectionCentroid.x, before[0]) && near(observer.selectionCentroid.y, before[1]), "translate_undo");
        const originalRotation = String(model().pose.rotation_world_from_model);
        command("rotateSelectedModels", [Qt.quaternion(Math.SQRT1_2, 0, 0, Math.SQRT1_2)]);
        const rotation = model().pose.rotation_world_from_model;
        verify(String(rotation) !== originalRotation
            && near(Math.hypot(rotation.scalar, rotation.x, rotation.y, rotation.z), 1), "rotate_selected");
        history.undo();
        verify(String(model().pose.rotation_world_from_model) === originalRotation, "rotate_undo");
        command("userZAxisRotateSelectedModels", [90]);
        verify(String(model().pose.rotation_world_from_model) !== originalRotation, "user_z_rotation");
        history.undo();
        command("orientSelectedModels", [0]);
        history.undo();
        verify(String(model().pose.rotation_world_from_model) === originalRotation, "face_orientation_undo");
        command("setSelectedModelOrientationAngles", [Qt.vector3d(10,20,30), Qt.vector3d(10,20,30)]);
        const angles = info.scene.visibleSelectedModelOrientationAngles_degrees(Qt.vector3d(10,20,30));
        verify(near(angles.x, 10) && near(angles.y, 20) && near(angles.z, 30), "orientation_angles");
        history.undo();
        const rotations = {};
        rotations[String(info.scene.modelIds[0])] = Qt.quaternion(1,0,0,0);
        command("applyAutoOrientRotations", [rotations]);
        verify(near(model().pose.rotation_world_from_model.scalar, 1), "auto_orientation_map");
        history.undo();
        command("setSelectedModelLockings", [4]);
        verify(info.scene.commonSelectedModelLocking === 4, "selected_locking");
        history.undo();
        const locks = {};
        locks[String(info.scene.modelIds[0])] = 3;
        command("setModelLockings", [locks]);
        verify(info.scene.commonSelectedModelLocking === 3, "locking_map");
        history.undo();
        command("changeSelectedModelsUnits", [2]);
        verify(model().pose.units === 2 && info.scene.areAllSelectedModelsInches, "change_units");
        history.undo();
        verify(model().pose.units === 1, "change_units_undo");
        const colorModelId = info.scene.modelIds[0];
        const originalColor = fixture.itemColor(info.scene, colorModelId);
        command("setColorOnSelectedModels", [Qt.rgba(1,0.2,0.3,1)]);
        verify(fixture.itemColor(info.scene, colorModelId) === String(Qt.rgba(1,0.2,0.3,1)), "selected_color");
        command("randomizeColorsOnSelectedModels", [[Qt.rgba(0,1,0,1)]]);
        verify(fixture.itemColor(info.scene, colorModelId) === "#00ff00", "randomized_color_palette");
        command("resetColorsOnSelectedModels");
        verify(fixture.itemColor(info.scene, colorModelId) === originalColor, "reset_colors");
        command("hideSelectedModels");
        verify(info.scene.visibleModelCount === 0 && info.scene.isAnyModelHidden, "hide_selected");
        history.undo();
        verify(info.scene.visibleModelCount === 1, "hide_undo");
        command("duplicateSelectedModels", [1]);
        verify(info.scene.modelCount === 2, "duplicate_selected");
        history.undo();
        verify(info.scene.modelCount === 1, "duplicate_undo");
        history.redo();
        command("oneOff_selectAllModels");
        command("groupSelectedModels");
        verify(info.scene.selectedModelGroupIds.length === 1, "group_models");
        command("ungroupSelectedModels");
        verify(info.scene.selectedModelGroupIds.length === 0, "ungroup_models");
        history.undo();
        verify(info.scene.selectedModelGroupIds.length === 1, "ungroup_undo");
        history.redo();
        command("oneOff_deselectAllModels");
        verify(info.scene.selectedModelCount === 0, "deselect_all");
        command("oneOff_setSelectedModels", [[info.scene.modelIds[0]]]);
        verify(info.scene.selectedModelCount === 1, "set_selected_ids");
        command("hideUnselectedModels");
        verify(info.scene.visibleModelCount === 1 && info.scene.modelCount === 2, "hide_unselected");
        command("showAllModels");
        verify(info.scene.visibleModelCount === 2, "show_all");
        command("setHiddenModels", [[info.scene.modelIds[0]]]);
        verify(info.scene.visibleModelCount === 1, "set_hidden_ids");
        command("showSelectedModels");
        verify(info.scene.visibleModelCount === 2, "show_selected");
        command("oneOff_selectOthers");
        verify(info.scene.selectedModelCount === 1, "select_others");
        command("oneOff_selectNextModel");
        command("oneOff_selectPreviousModel");
        command("oneOff_shiftSelectedModelIndex", [1]);
        verify(info.scene.selectedModelCount === 1, "shift_selection");
        command("addBuildVolume");
        verify(info.buildVolumeCount === 2, "add_build_volume");
        command("setBuildVolumeName", [1, "Commands β"]);
        command("oneOff_switchToBuildVolume", [1]);
        verify(info.activeBuildVolumeName === "Commands β", "rename_switch_volume");
        command("oneOff_switchToBuildVolume", [0]);
        command("sendSelectedModelsToBuildVolume", [1]);
        verify(info.scene.modelCount === 1, "move_selected_to_volume");
        history.undo();
        verify(info.scene.modelCount === 2, "move_volume_undo");
        command("clearBuildVolume", [0]);
        verify(info.scene.modelCount === 0, "clear_volume");
        history.undo();
        verify(info.scene.modelCount === 2, "clear_volume_undo");
        command("deleteSelectedModels");
        verify(info.scene.modelCount === 1, "delete_selected");
        history.undo();
        verify(info.scene.modelCount === 2, "delete_undo");
        command("removeBuildVolume", [1]);
        verify(info.buildVolumeCount === 1, "remove_volume");
        history.undo();
        verify(info.buildVolumeCount === 2, "remove_volume_undo");
        command("duplicateBuildVolume", [0]);
        verify(info.buildVolumeCount === 3, "duplicate_volume");
        history.undo();
        verify(info.buildVolumeCount === 2, "duplicate_volume_undo");
        command("oneOff_switchToBuildVolume", [0]);
        command("oneOff_setSelectedModels", [[info.scene.modelIds[0]]]);
        command("sendSelectedModelsToNewBuildVolume");
        observed = {volumes:info.buildVolumeCount, active:info.activeBuildVolumeIndex,
            models:info.scene.modelCount, selected:info.scene.selectedModelCount};
        verify(info.buildVolumeCount === 3, "move_to_new_volume");
        while (history.canUndo && info.buildVolumeCount > 2) history.undo();
        command("oneOff_switchToBuildVolume", [0]);
        verify(info.buildVolumeCount === 2 && info.scene.modelCount === 2, "new_volume_move_undo");
        const workspace = info.scene.workspace;
        command("setWorkspace", [1]);
        verify(info.scene.workspace === 1, "set_workspace");
        history.undo();
        verify(info.scene.workspace === workspace, "workspace_undo");
        command("startNewProject", [0, true]);
        verify(info.buildVolumeCount === 1 && info.scene.modelCount === 0
            && info.scene.workspace === 0, "start_new_project");
        history.undo();
        verify(info.buildVolumeCount === 2 && info.scene.modelCount === 2, "new_project_undo");
        Qt.exit(0);
    }
    onTriggered: {
        try {
            const args = Qt.application.arguments;
            const profile = resolver.resolve({machine_type_id:"FORM-4-0", required_capabilities:[],
                versioned_material_code:"FLGPBK05", layer_thickness_mm:0.1});
            verify(profile && commands.requestedDuplicateCount === 1, "command_initial_state");
            let requests = 0;
            commands.duplicateSelectedModelsRequested.connect(function() { requests++; });
            for (const count of [-3, 0, 1, 7, 7]) {
                commands.requestDuplicateSelectedModels(count);
                verify(commands.requestedDuplicateCount === Math.max(1,count), "duplicate_request_clamp");
            }
            verify(requests === 5, "repeated_duplicate_request_notifies");
            verify(fixture.save(commands, args[args.indexOf("--test-root") + 1]), "command_contract_snapshot");
            command("changeActivePrintSettingWithAutoPrinterSelection", [profile]);
            verify(info.activePrintSetting.versionedMaterialCode === "FLGPBK05", "form4_profile_setup");
            task = mesh.createTask(args[args.indexOf("--source-url") + 1]);
            task.returning.connect(function(status) {
                try {
                    verify(status === Task.I_Task.Succeeded, "model_load_failed");
                    command("pushToActiveBuildVolume", [mesh.resultScene(), "Commands geometry fixture"]);
                    verifyMutations();
                } catch(error) { fail(error); }
            });
            task.start();
        } catch(error) { fail(error); }
    }
}
