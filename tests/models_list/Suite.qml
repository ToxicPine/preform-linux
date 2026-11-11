import QtQml
import LibPreForm.Native 1.0 as Native
import Task 1.0 as Task
import ModelEditUtils 1.0 as Edit
import NativeModelsListFixture 1.0

Timer {
    id: check
    required property string mode
    interval: 1
    running: true
    readonly property ModelsListFixture fixture: ModelsListFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.SceneFactory scenes: Native.SceneFactory {}
    readonly property Native.MaterialCostRegistry costs: Native.MaterialCostRegistry {}
    readonly property Native.ModelsListViewModel model: Native.ModelsListViewModel {
        scene: Native.ProjectInfo.scene
    }
    property var controller
    property var task
    property var future
    property string labelId
    property real uneditedVolume: 0
    property string cameraBefore
    property string phase: "create"
    property var notices: []
    property var snapshots: []
    property var retainedScene
    readonly property Connections changes: Connections {
        target: model
        function onSceneChanged() { check.notices.push("scene"); }
        function onMeshEditModeControllerChanged() { check.notices.push("controller"); }
        function onExpansionChanged() { check.notices.push("expansion"); }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function data(row, role) { return model.data(model.index(row, 0), role); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "models_list", mode, phase,
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            rows: model.rowCount(), notices, changes: fixture.changes(), snapshots}));
        Qt.exit(1);
    }
    function reset() { notices = []; fixture.clearChanges(); }
    function inspect() {
        try {
            phase = "rows";
            fixture.observe(model);
            verify(fixture.check(model) && model.rowCount() === 1, "native_model_rows");
            const cage = mode === "cage";
            const args = Qt.application.arguments;
            const root = args[args.indexOf("--test-root") + 1];
            verify(fixture.saveModel(model, root + "model.json"), "model_contract");
            const name = cage ? "Cage λ" : "Cube λ";
            snapshots = [data(0, 267), data(0, 265), data(0, 268), data(0, 270)];
            verify(data(0, 265) === name && data(0, 266) === name
                && model.qml_getNameAtIndex(0) === name && model.qml_getModelIdAtIndex(0) === data(0, 267),
                "native_names_and_lookup");
            verify(data(0, 259) === 0 && data(0, 260) === cage && data(0, 261) === false
                && data(0, 262) === (cage ? 1 : 0) && data(0, 263) === ""
                && data(0, 270) === cage && data(0, 271) === false, "hierarchy_and_group_geometry");
            verify(data(0, 269) === "" && String(data(0, 258)) === data(0, 267), "native_ids_and_selection");
            verify(model.qml_getNameAtIndex(-1) === "" && model.qml_getModelIdAtIndex(1000) === ""
                && data(0, 264) === undefined, "out_of_range_and_reserved_role");
            verify(fixture.discardReturns(model, costs), "discarded_method_return_storage");
            const first = scenes.makeCopy(model.scene);
            verify(first && first !== model.scene, "independent_scene_copy");
            model.scene = first;
            retainedScene = scenes.makeCopy(first);
            reset();
            model.scene = retainedScene;
            fixture.disposeObject(first);
            verify(model.scene === retainedScene && model.rowCount() === 1
                && notices.length === 0 && fixture.changes().length === 0,
                "equal_scene_retargets_weak_lifetime_without_row_changes");
            reset();
            verify(fixture.refresh(controller), "native_data_ready");
            verify(notices.length === 0 && fixture.changes().length === 0, "equal_data_ready_is_silent");
            model.meshEditModeController = controller;
            verify(fixture.refresh(controller) && notices.length === 0 && fixture.changes().length === 0,
                "equal_controller_keeps_subscription_without_duplicate_notifications");
            if (cage) {
                phase = "expansion";
                model.qml_expandElement(data(0, 258));
                const updates = fixture.changes();
                verify(model.rowCount() === 2 && data(0, 261) === true && data(1, 265) === "Cube λ"
                    && data(1, 259) === 1 && data(1, 263) === data(0, 267), "expanded_hierarchy");
                verify(updates.length === 2 && updates[0].event === "change" && updates[0].first === 0
                    && updates[0].roles.length === 0 && updates[1].event === "insert" && updates[1].first === 1,
                    "incremental_expansion_rows");
                verify(JSON.stringify(notices) === '["scene","expansion"]', "expansion_notification_order");
                reset();
                model.qml_expandElement(data(0, 258));
                verify(notices.length === 0 && fixture.changes().length === 0, "expansion_idempotent");
                model.qml_collapseElement(data(0, 258));
                verify(model.rowCount() === 1 && fixture.changes()[1].event === "remove"
                    && JSON.stringify(notices) === '["scene","expansion"]', "collapse_tail");
            }
            if (mode === "labels") {
                phase = "labels";
                verify(data(0, 268).length === 0, "rest_labels_have_no_interactive_history");
                uneditedVolume = model.scene.visibleModelsVolume_withoutSupports_mm3;
                model.scene = scenes.copyWithModelsSelected(model.scene, []);
                phase = "enter-edit";
                controller.qml_enterMeshLabelMode(model.scene);
                controller.setIsEditingEnabled(true);
                verify(controller.isActive, "native_label_editing_started");
                verify(fixture.previewLabel(Native.ProjectInfo, controller, model.scene, data(0, 258), "Label λ"),
                    "native_label_preview_requested");
                settled.start();
                return;
            }
            finish();
        } catch (error) { fail(error); }
    }
    function finish() {
        try {
            phase = "lifetime";
            reset();
            model.meshEditModeController = null;
            verify(model.rowCount() === 0 && JSON.stringify(notices) === '["controller","scene"]',
                "clearing_controller_clears_rows");
            model.meshEditModeController = controller;
            verify(model.rowCount() === 1, "restored_provider_rows");
            verify(fixture.releaseController(controller), "native_controller_released");
            controller = null;
            verify(model.meshEditModeController === null && model.rowCount() === 0,
                "provider_destruction_clears_weak_pointer");
            model.scene = null;
            verify(model.scene === null && model.rowCount() === 0, "clear_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            controller = fixture.createController(Native.ProjectInfo);
            verify(controller && !controller.isActive, "native_controller");
            model.meshEditModeController = controller;
            const args = Qt.application.arguments;
            const source = args.indexOf("--source-url");
            verify(source >= 0, "source_argument");
            task = loader.createTask(args[source + 1]);
            verify(task, "load_task");
            task.returning.connect(status => {
                try {
                    verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load_fixture");
                    Qt.callLater(inspect);
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settled: Timer {
        interval: 250
        repeat: true
        property int ticks: 0
        onTriggered: {
            try {
                const values = check.data(0, 268);
                if (check.phase === "enter-edit") {
                    if (!check.fixture.acceptLabel(Native.ProjectInfo, check.controller)) {
                        if (++ticks > 120) {
                            check.snapshots.push(check.fixture.labelState(Native.ProjectInfo, check.controller));
                            check.fail("native_label_preview_timeout");
                        }
                        return;
                    }
                    check.phase = "accept-edit";
                    return;
                }
                if (values.length !== 1) {
                    if (++ticks > 120) check.fail("live_labels_timeout");
                    return;
                }
                stop();
                check.phase = "live-labels";
                check.verify(values[0].labelText === "Label λ" && /^[0-9a-f-]{36}$/.test(values[0].labelId),
                    "live_state_labels");
                check.labelId = values[0].labelId;
                check.verify(check.data(0, 269) === check.labelId, "created_label_is_selected");
                const args = Qt.application.arguments;
                const root = args[args.indexOf("--test-root") + 1];
                check.verify(check.fixture.saveLabel(values[0], root + "label.json"), "label_gadget_contract");
                values[0].labelText = "local copy";
                check.verify(check.data(0, 268)[0].labelText === "Label λ", "label_values_are_snapshots");
                check.reset();
                check.verify(check.fixture.refresh(check.controller) && check.notices.length === 0
                    && check.fixture.changes().length === 0, "equal_live_state_is_silent");
                check.phase = "apply-labels";
                check.future = check.scenes.makeFutureScene();
                check.verify(check.future && !check.future.isFinished, "native_scene_future");
                check.task = check.controller.qml_makeApplyMeshEditsTask(check.future);
                check.verify(check.task, "native_label_apply_task");
                check.task.returning.connect(check.applied);
                check.task.start();
            } catch (error) { check.fail(error); }
        }
    }
    function applied(status) {
        try {
            verify(status === Task.I_Task.Succeeded && future.isFinished && future.data,
                "native_labels_applied");
            retainedScene = scenes.makeCopy(future.data);
            const tree = fixture.treeItems(retainedScene);
            verify(tree && tree.length === 1 && tree[0].edits.length === 1
                && tree[0].edits[0].kind === 0 && tree[0].edits[0].text === "Label λ"
                && String(tree[0].edits[0].id).replace(/[{}]/g, "") === labelId,
                "saved_project_tree_label");
            const renamed = Edit.ModelEditUtilsTaskFactory.qml_renameLabelText(
                retainedScene, tree[0].id, String(tree[0].edits[0].id), "Renamed κ");
            verify(renamed && fixture.treeItems(renamed)[0].edits[0].text === "Renamed κ"
                && fixture.treeItems(retainedScene)[0].edits[0].text === "Label λ", "native_label_rename_snapshot");
            const removed = Edit.ModelEditUtilsTaskFactory.qml_removeMeshEditById(
                renamed, tree[0].id, String(tree[0].edits[0].id));
            verify(removed && fixture.treeItems(removed)[0].edits.length === 0, "native_label_remove");
            verify(retainedScene.visibleModelsVolume_withoutSupports_mm3 > uneditedVolume,
                "native_label_changes_geometry");
            controller.qml_exitMeshEditMode();
            model.scene = retainedScene;
            verify(fixture.refresh(controller) && !controller.isActive && model.rowCount() === 1,
                "exit_native_editing");
            const values = data(0, 268);
            verify(values.length === 1 && values[0].labelText === "Label λ"
                && values[0].labelId === labelId && data(0, 269) === "",
                "applied_interactive_history_keeps_label_identity");
            reset();
            verify(fixture.refresh(controller) && notices.length === 0 && fixture.changes().length === 0,
                "equal_saved_history_is_silent");
            model.qml_handleMeshLabelClick(data(0, 267), labelId);
            verify(data(0, 269) === "" && notices.length === 0, "inactive_click_ignored");
            phase = "click-label";
            controller.qml_enterMeshLabelMode(model.scene);
            verify(controller.isActive && fixture.refresh(controller) && data(0, 269) === "",
                "native_edit_mode_reentered_without_selection");
            controller.setIsEditingEnabled(false);
            reset();
            model.qml_handleMeshLabelClick(data(0, 267), labelId);
            verify(data(0, 269) === "" && notices.length === 0, "disabled_click_ignored");
            controller.setIsEditingEnabled(true);
            model.qml_handleMeshLabelClick(data(0, 267), labelId);
            phase = "selection-notification";
            selectionSettled.start();
        } catch (error) { fail(error); }
    }
    function selected() {
        try {
            verify(fixture.changes().length === 1, "native_click_selects_label");
            reset();
            model.qml_handleMeshLabelClick("invalid", labelId);
            model.qml_handleMeshLabelClick(data(0, 267), "invalid");
            verify(data(0, 269) === labelId && notices.length === 0
                && fixture.changes().length === 0, "unknown_label_click_ignored");
            model.cameraManager = Native.CameraManager;
            const state = fixture.cameraState(model.cameraManager);
            verify(state.length === 8, "native_camera_state");
            cameraBefore = JSON.stringify(state);
            reset();
            model.qml_handleMeshLabelClick(data(0, 267), labelId);
            verify(data(0, 269) === labelId && notices.length === 0
                && fixture.changes().length === 0, "repeated_selection_keeps_rows");
            phase = "camera";
            cameraSettled.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer selectionSettled: Timer {
        interval: 25
        repeat: true
        property int ticks: 0
        onTriggered: {
            if (check.data(0, 269) !== check.labelId) {
                if (++ticks > 120) check.fail("native_selection_notification_timeout");
                return;
            }
            stop();
            check.selected();
        }
    }
    readonly property Timer cameraSettled: Timer {
        interval: 1000
        onTriggered: {
            try {
                const state = check.fixture.cameraState(check.model.cameraManager);
                check.snapshots = [state, check.cameraBefore];
                check.verify(state.length === 8 && state.every(Number.isFinite)
                    && JSON.stringify(state) !== check.cameraBefore, "label_click_moves_native_camera");
                check.model.cameraManager = null;
                check.controller.qml_exitMeshEditMode();
                check.verify(check.fixture.refresh(check.controller), "native_edit_mode_exited_after_click");
                check.finish();
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer {
        interval: 120000
        running: true
        onTriggered: check.fail("timeout")
    }
}
