import QtQuick
import QtQuick.Window
import QtQml.StateMachine as SM
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native
import NativeMultiBodyFixture 1.0

Window {
    id: check
    width: 1400; height: 1000; visible: true
    readonly property var applicationWindow: check
    readonly property MultiBodyFixture fixture: MultiBodyFixture {}
    readonly property Native.ProjectLoader initial: Native.ProjectLoader {}
    readonly property Native.ProjectTasks commands: Native.ProjectTasks {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property string name: argument("--case")
    readonly property bool original: name.startsWith("original_")
    readonly property string action: name.replace(/^original_/, "")
    readonly property bool headless: action === "headless"
    readonly property bool forced: action === "force"
    readonly property Component backendComponent: Component { PreForm.QmlImportSTLOBJState {} }
    property var backend: null
    property var handles: []
    property var baseline: []
    property string baselineIds
    property string baselineSupports
    property int baselineCount
    property int baselineVolumes
    property int metadataSeen: 0
    property bool promptSeen: false
    property bool dialogResolved: false
    property bool interrupted: false
    property bool oldFinished: false
    property int generation: 0
    property var trace: []
    property var observations: ({})
    property var incomingIds: []
    property var incoming: []
    readonly property Native.ProjectItemModel tree: Native.ProjectItemModel {
        projectInfoProvider: Native.ProjectInfo
        commandRunner: Native.CommandHistory
    }

    function argument(key) {
        const index = Qt.application.arguments.indexOf(key);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function ids(scene) { return scene.modelIds.map(String).sort(); }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_multibody", name,
            format: argument("--format"), code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            interaction: backend ? backend.currentInteraction : -1, metadataSeen, promptSeen,
            generation, trace, observations}));
        Qt.exit(1);
    }
    function untouched() {
        verify(JSON.stringify(ids(info.scene)) === baselineIds && info.scene.modelCount === baselineCount,
            "live_models_changed_before_commit");
        verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
            "live_supports_changed_before_commit");
        verify(!history.canUndo && !history.canRedo, "history_changed_before_commit");
    }
    function sourceUrls() {
        if (!generation && ["cancel_running", "reset_overlap", "destroy_running"].indexOf(action) >= 0) {
            // Tiny 3MF metadata reads can finish between the SDK's progress
            // notifications. Keep real reads active until cancellation arrives.
            return Array(argument("--format") === "3mf" ? 5000 : 100).fill(argument("--source-url"));
        }
        return action === "mixed" ? [argument("--source-url"), argument("--second-url")]
            : [argument("--source-url")];
    }
    function expectedCount() {
        if (generation || headless || ["combined", "single"].indexOf(action) >= 0) return 1;
        return action === "mixed" ? 3 : 2;
    }
    function centers(rows) {
        return rows.map(row => [0, 1, 2].map(axis => (row.bounds[axis] + row.bounds[axis + 3]) / 2));
    }
    function verifyIncoming() {
        untouched();
        const scene = backend.qml_getImportedScene();
        verify(scene && scene.modelCount === expectedCount(), "incoming_scene_not_imported_only");
        incomingIds = ids(scene);
        verify(incomingIds.every(id => JSON.parse(baselineIds).indexOf(id) < 0), "incoming_contains_old_models");
        verify(JSON.stringify(ids(backend.qml_getImportedScene())) === JSON.stringify(incomingIds),
            "incoming_identities_changed");
        incoming = fixture.snapshot(scene);
        verify(incoming.length === expectedCount(), "incoming_native_models_missing");
        observations.incoming = centers(incoming);
        if (expectedCount() === 2) {
            const positions = centers(incoming);
            verify(Math.abs(Math.abs(positions[0][0] - positions[1][0]) - 30) < 0.01,
                "incoming_x_layout_lost");
            if (argument("--format") === "3mf")
                verify(Math.abs(Math.abs(positions[0][2] - positions[1][2]) - 30) < 0.01,
                    "incoming_z_layout_lost");
        }
    }
    function group() {
        const volume = tree.index(0, 0);
        for (let row = 0; row < tree.rowCount(volume); ++row) {
            const value = tree.data(tree.index(row, 0, volume), 258);
            if (value.name === "Imported bodies") return value;
        }
        return null;
    }
    function succeeded() {
        try {
            if (action === "reset_overlap" && !oldFinished) { completionWait.restart(); return; }
            verify(metadataSeen > 0, "metadata_stage_skipped");
            const shouldPrompt = !headless && !forced && action !== "single" && !generation;
            verify(promptSeen === shouldPrompt, "metadata_prompt_policy");
            verify(!original || dialogResolved === shouldPrompt, "original_dialog_not_used");
            const grouped = action === "group" ? group() : null;
            const expected = expectedCount() + (grouped ? 1 : 0);
            verify(info.scene.modelCount === baselineCount + expected && history.canUndo,
                "commit_model_count");
            const current = grouped
                ? fixture.snapshot(info.scene, baseline.map(row => row.id).concat(grouped.subTreeModelIds))
                : fixture.snapshot(info.scene);
            for (const model of baseline) {
                const preserved = current.find(row => String(row.id) === String(model.id));
                verify(preserved && preserved.identity === model.identity
                    && JSON.stringify(preserved.bounds) === JSON.stringify(model.bounds)
                    && preserved.volume === model.volume, "preexisting_model_changed");
            }
            verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                "preexisting_supports_changed");
            const added = current.filter(row => JSON.parse(baselineIds).indexOf(String(row.id)) < 0);
            verify(added.length === expectedCount(), "committed_native_models_missing");
            observations.placed = centers(added);
            if (added.length === 2 && ["preserve", "group"].indexOf(action) >= 0) {
                const positions = centers(added);
                verify(Math.abs(Math.abs(positions[0][0] - positions[1][0]) - 30) < 0.01,
                    "preserved_x_layout_changed");
                verify(Math.abs(positions[0][1] - positions[1][1]) < 0.01,
                    "preserved_y_layout_changed");
                // The pinned printer policy drops each body to the platform in
                // both modes. Preserve Layout keeps their XY arrangement.
                verify(Math.abs(positions[0][2] - positions[1][2]) < 0.01,
                    "native_platform_placement_changed");
            } else if (!baseline.length && added.length === 2) {
                const positions = centers(added);
                const distance = Math.hypot(positions[0][0] - positions[1][0],
                    positions[0][1] - positions[1][1]);
                verify(distance > 20 && distance < 28,
                    "separate_models_not_repositioned");
            }
            if (action !== "single" && action !== "mixed") {
                const total = added.reduce((value, row) => value + row.volume, 0);
                const expectedVolume = argument("--format") === "3mf" ? 16000 : 8 * Math.PI * 1000 / 3;
                verify(Math.abs(total - expectedVolume) / expectedVolume < 0.003, "imported_geometry_changed");
            }
            const committed = added.map(row => String(row.id)).sort();
            if (action === "group") verify(grouped && grouped.numChildren === 2
                && JSON.stringify(grouped.subTreeModelIds.map(String).sort()) === JSON.stringify(committed),
                "import_group_contains_old_models");
            if (!original) {
                backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
                observations.incomingIds = incomingIds;
                observations.committedIds = committed;
                verify(committed.every(id => incomingIds.indexOf(id) < 0), "native_import_id_rekey_skipped");
                verify(JSON.stringify(ids(info.scene)) === JSON.stringify(JSON.parse(baselineIds)
                    .concat(committed, grouped ? [String(grouped.modelId)] : []).sort()),
                    "idempotent_commit_changed_identities");
            }
            const finalIds = JSON.stringify(ids(info.scene));
            history.undo();
            verify(JSON.stringify(ids(info.scene)) === baselineIds && !history.canUndo && history.canRedo,
                "import_not_one_undo");
            verify(JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort()) === baselineSupports,
                "undo_changed_supports");
            history.redo();
            verify(JSON.stringify(ids(info.scene)) === finalIds && history.canUndo && !history.canRedo,
                "redo_changed_identities");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    function restartImport(destroy) {
        const previous = backend;
        interrupted = true;
        generation++;
        if (destroy) {
            backend = null;
            previous.destroy();
        } else previous.qml_Reset();
        untouched();
        Qt.callLater(() => {
            try {
                if (destroy) backend = backendComponent.createObject(check);
                backend.fileUrls = sourceUrls();
                backend.headlessMode = true;
                backend.qml_StartSTLOBJLoading(10, 5);
                advance();
            } catch (error) { fail(error); }
        });
    }
    function advance() {
        try {
            untouched();
            const state = backend.currentInteraction;
            if (backend.qml_IsInProcessingState()) {
                const task = backend.qml_ProcessSTLOBJLoading(info.scene);
                verify(task && !backend.qml_ProcessSTLOBJLoading(info.scene), "worker_ownership");
                handles.push(task);
                const taskGeneration = generation;
                if (state === PreForm.QmlImportSTLOBJState.LoadingMultiModelMetadata) {
                    if (action === "capture") {
                        backend.fileUrls = [argument("--second-url")];
                        backend.headlessMode = true;
                        backend.shouldForceImportAsMultiModel = true;
                        backend.qml_StartSTLOBJLoading(0, 0);
                    }
                    if (action === "change_target") verify(commands.duplicateBuildVolume(0), "change_target_failed");
                    if (!generation && ["cancel_running", "reset_overlap", "destroy_running"].indexOf(action) >= 0)
                        task.progressChanged.connect(() => {
                            try {
                                if (interrupted || task.progress <= 0 || task.progress >= 1) return;
                                if (action === "cancel_running") { interrupted = true; task.cancel(); }
                                else restartImport(action === "destroy_running");
                            } catch (error) { fail(error); }
                        });
                }
                task.returning.connect(status => {
                    try {
                        if (taskGeneration !== generation) {
                            verify(status === 2, "abandoned_metadata_not_canceled");
                            oldFinished = true;
                            return;
                        }
                        if (["cancel_metadata", "cancel_running"].indexOf(action) >= 0) {
                            verify(status === 2 && backend.currentInteraction === PreForm.QmlImportSTLOBJState.Canceled,
                                "metadata_not_canceled");
                            verify(action !== "cancel_running" || interrupted, "running_metadata_not_interrupted");
                            untouched(); Qt.exit(0); return;
                        }
                        if (action === "change_target") {
                            verify(backend.currentInteraction === PreForm.QmlImportSTLOBJState.ShowErrors
                                && info.buildVolumeCount === baselineVolumes + 1 && history.canUndo,
                                "changed_target_accepted");
                            history.undo();
                            verify(!history.canUndo && history.canRedo, "target_change_added_import_command");
                            history.clear(); untouched(); Qt.exit(0); return;
                        }
                        verify(status === 0 || action === "invalid", "native_worker_failed");
                        advance();
                    } catch (error) { fail(error); }
                });
                if (action === "cancel_metadata") task.cancel(); else task.start();
                return;
            }
            if (action === "invalid") {
                verify(state === PreForm.QmlImportSTLOBJState.ShowErrors && backend.qml_GetErrors().length > 0
                    && !promptSeen && backend.qml_getImportedScene()
                    && backend.qml_getImportedScene().modelCount === 0, "invalid_metadata_hid_reader_error");
                Qt.exit(0); return;
            }
            if (state === PreForm.QmlImportSTLOBJState.PromptMultiModel) {
                verify(!promptSeen, "duplicate_multi_model_prompt");
                promptSeen = true;
                const split = action !== "combined";
                backend.qml_ResolveMultiModel(split, action === "preserve" || action === "group");
                advance(); return;
            }
            verify(state === PreForm.QmlImportSTLOBJState.Finished, "desktop_import_not_finished");
            verifyIncoming();
            backend.qml_ImportModelsAndMaybeMakeAModelGroup(history, info);
            succeeded();
        } catch (error) { fail(error); }
    }
    Connections {
        target: check.backend
        function onInteractionChanged() {
            check.trace.push(check.backend.currentInteraction);
            if (check.backend.currentInteraction === PreForm.QmlImportSTLOBJState.LoadingMultiModelMetadata)
                check.metadataSeen++;
        }
    }
    SM.StateMachine {
        id: machine
        initialState: importer
        PreForm.ImportSTLOBJState {
            id: importer
            headlessMode: check.headless
            shouldForceImportAsMultiModel: check.forced
            fileUrls: check.sourceUrls()
            onReturnSucceeded: check.succeeded()
            onReturnAborted: {
                try {
                    check.verify(check.action === "cancel" && check.dialogResolved, "unexpected_original_abort");
                    check.untouched(); Qt.exit(0);
                } catch (error) { check.fail(error); }
            }
        }
    }
    Timer {
        interval: 20; repeat: true; running: check.original
        onTriggered: {
            try {
                if (check.dialogResolved || !check.backend
                    || check.backend.currentInteraction !== PreForm.QmlImportSTLOBJState.PromptMultiModel) return;
                const dialog = importer.view;
                if (!dialog || dialog.testAutomationBaseName !== "TA_MultiModelFilesDialog") return;
                dialog.parent = check.contentItem;
                dialog.width = check.width; dialog.height = check.height;
                check.verify(dialog.leftFooterButtons.length === 1 && dialog.rightFooterButtons.length === 2,
                    "original_dialog_choices");
                check.verify(dialog.leftFooterButtons[0].text === "Keep Combined"
                    && dialog.rightFooterButtons[0].text === "Separate and Preserve Layout"
                    && dialog.rightFooterButtons[1].text === "Separate Models", "original_dialog_labels");
                check.untouched();
                check.promptSeen = true; check.dialogResolved = true;
                if (check.action === "cancel") dialog.rejected();
                else if (check.action === "combined") dialog.leftFooterButtons[0].clicked();
                else dialog.rightFooterButtons[check.action === "preserve" ? 0 : 1].clicked();
            } catch (error) { check.fail(error); }
        }
    }
    Timer { id: completionWait; interval: 20; onTriggered: check.succeeded() }
    function begin() {
        history.clear();
        baselineIds = JSON.stringify(ids(info.scene)); baselineCount = info.scene.modelCount;
        baselineSupports = JSON.stringify(info.scene.haveSupportsModelIds.map(String).sort());
        baselineVolumes = info.buildVolumeCount; baseline = fixture.snapshot(info.scene);
        if (original) {
            backend = fixture.backend(importer);
            verify(backend, "original_backend_missing");
            machine.start();
        } else {
            backend = backendComponent.createObject(check);
            backend.fileUrls = sourceUrls(); backend.headlessMode = headless;
            backend.shouldForceImportAsMultiModel = forced;
            backend.shouldGroupImportedModels = action === "group";
            backend.importedModelsGroupName = "Imported bodies";
            backend.qml_StartSTLOBJLoading(10, 5);
            verify(backend.currentInteraction === PreForm.QmlImportSTLOBJState.LoadingMultiModelMetadata,
                "missing_metadata_start");
            advance();
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            verify(fixture.initialize(argument("--vendor-library")), "native_fixture_unavailable");
            if (!argument("--target-form")) begin();
            else {
                const task = initial.createTask(argument("--target-form"));
                verify(task, "baseline_task_unavailable"); handles.push(task);
                task.returning.connect(status => {
                    try { verify(status === 0 && initial.applyResult(), "baseline_load_failed"); begin(); }
                    catch (error) { fail(error); }
                });
                task.start();
            }
        } catch (error) { fail(error); }
    })
    Timer { running: true; interval: 150000; onTriggered: check.fail("timeout") }
}
