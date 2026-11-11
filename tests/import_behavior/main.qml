import QtQuick
import LibPreForm 1.0 as PreForm
import LibPreForm.Native 1.0 as Native

Item {
    id: check
    readonly property Native.ModelLoader reference: Native.ModelLoader {}
    readonly property PreForm.QmlImportSTLOBJState controller: PreForm.QmlImportSTLOBJState {}
    readonly property var info: Native.ProjectInfo
    readonly property var history: Native.CommandHistory
    readonly property var oracle: JSON.parse(argument("--oracle"))
    property var scenarios: []
    property int index: -1
    property var current
    property var handles: []
    property var trace: []
    property int metadataReads: 0
    property bool multiPrompt: false
    property bool repairPrompt: false
    property bool repairWorker: false
    property real volumeFactor

    function argument(key) {
        const index = Qt.application.arguments.indexOf(key);
        return index < 0 ? "" : Qt.application.arguments[index + 1];
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "import_behavior", index,
            kind: current ? current.kind : "reference", flags: current ? current.flags : {},
            code: typeof error === "string" ? error : "qml_exception",
            line: typeof error === "string" ? 0 : error.lineNumber || 0, trace,
            interaction: controller.currentInteraction, metadataReads, multiPrompt, repairPrompt, repairWorker}));
        Qt.exit(1);
    }
    function untouched() {
        verify(info.scene.modelCount === 0 && !history.canUndo && !history.canRedo,
            "mode_probe_changed_project");
    }
    function configure(flags) {
        controller.scanToModelMode = !!flags.scan;
        controller.headlessMode = !!flags.headless;
        controller.importForModelReload = !!flags.reload;
        controller.silentModelReload = !!flags.silent_reload;
        controller.shouldForceImportAsMultiModel = false;
        controller.shouldGroupImportedModels = false;
    }
    function next() {
        try {
            untouched();
            controller.qml_Reset(); handles = []; trace = [];
            metadataReads = 0; multiPrompt = false; repairPrompt = false; repairWorker = false;
            if (++index === scenarios.length) { Qt.exit(0); return; }
            current = scenarios[index];
            configure(current.initial || current.flags);
            controller.fileUrls = [argument(current.kind === "metadata" ? "--multi-url"
                : current.kind === "repair" ? "--broken-url" : "--invalid-url")];
            controller.qml_StartSTLOBJLoading(10, 5);
            configure(current.flags);
            advance();
        } catch (error) { fail(error); }
    }
    function advance() {
        untouched();
        if (controller.qml_IsInProcessingState()) {
            const task = controller.qml_ProcessSTLOBJLoading(info.scene);
            verify(task, "mode_worker_missing"); handles.push(task);
            const state = controller.currentInteraction;
            trace.push(state);
            if (state === PreForm.QmlImportSTLOBJState.LoadingMultiModelMetadata) ++metadataReads;
            if (state === PreForm.QmlImportSTLOBJState.RepairingSTLOBJ) repairWorker = true;
            task.returning.connect(status => {
                try { verify(status === 0, "mode_worker_failed"); advance(); }
                catch (error) { fail(error); }
            });
            task.start(); return;
        }
        const state = controller.currentInteraction;
        trace.push(state);
        if (state === PreForm.QmlImportSTLOBJState.PromptMultiModel) {
            verify(current.kind === "metadata" && current.expected.metadata && !current.flags.headless
                && !multiPrompt, "unexpected_mode_multi_prompt");
            multiPrompt = true; controller.qml_ResolveMultiModel(false, false); advance(); return;
        }
        if (state === PreForm.QmlImportSTLOBJState.PromptRepair) {
            verify(current.kind === "repair" && current.expected.repair === "prompt" && !repairPrompt,
                "unexpected_mode_repair_prompt");
            repairPrompt = true; controller.qml_IgnoreBrokenModels(false); advance(); return;
        }
        if (current.kind === "errors") {
            const expected = current.expected.errors === "prompt" ? PreForm.QmlImportSTLOBJState.ShowErrors
                : current.expected.errors === "abort" ? PreForm.QmlImportSTLOBJState.Aborted
                : PreForm.QmlImportSTLOBJState.Finished;
            verify(state === expected && controller.qml_GetErrors().length > 0, "mode_error_priority");
            const incoming = controller.qml_getImportedScene();
            if (incoming) verify(incoming.modelCount === 0, "failed_mode_kept_geometry");
        } else {
            verify(state === PreForm.QmlImportSTLOBJState.Finished, "mode_did_not_finish");
            const incoming = controller.qml_getImportedScene();
            verify(incoming && incoming.modelCount === 1, "mode_result_missing");
            if (current.kind === "metadata") {
                verify(metadataReads === (current.expected.metadata ? 1 : 0), "mode_metadata_priority");
                verify(multiPrompt === (current.expected.metadata && !current.flags.headless), "mode_multi_prompt_priority");
                verify(Math.abs(incoming.visibleModelsVolume_withoutSupports_mm3 / volumeFactor - 16000) < 0.01,
                    "mode_multi_geometry_changed");
            } else {
                verify(repairPrompt === (current.expected.repair === "prompt"), "mode_repair_prompt_priority");
                verify(repairWorker === (current.expected.repair !== "skip"), "mode_repair_worker_priority");
                const expected = current.expected.repair === "skip" ? 1000 / 12 : 1000 / 6;
                verify(Math.abs(incoming.visibleModelsVolume_withoutSupports_mm3 / volumeFactor - expected) < 0.001,
                    "mode_repair_geometry_changed");
            }
        }
        untouched(); Qt.callLater(next);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            for (const entry of oracle) for (const kind of ["metadata", "repair", "errors"])
                scenarios.push({kind, flags: entry.flags, expected: entry.expected});
            for (const entry of [
                {initial: {scan: true}, final: 0},
                {initial: {}, final: 1},
                {initial: {reload: true, silent_reload: true}, final: 8},
                {initial: {scan: true, headless: true}, final: 1}
            ]) scenarios.push({kind: "metadata", initial: entry.initial,
                flags: oracle[entry.final].flags, expected: oracle[entry.final].expected});
            const task = reference.createTask(argument("--complete-url"));
            verify(task, "reference_task_missing"); handles.push(task);
            task.returning.connect(status => {
                try {
                    verify(status === 0, "reference_task_failed");
                    const metadata = reference.resultMetadata();
                    verify(Math.abs(metadata.volumeMm3 - 1000 / 6) < 0.001, "reference_geometry_changed");
                    volumeFactor = reference.resultScene().visibleModelsVolume_withoutSupports_mm3 / metadata.volumeMm3;
                    verify(Number.isFinite(volumeFactor) && volumeFactor > 0, "reference_correction_invalid");
                    history.clear(); next();
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    })
}
