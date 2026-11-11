import QtQuick
import Core.Scene 1.0 as Scene
import FeatureFlags 1.0 as Flags
import Form4.Tasks 1.0 as Form4Tasks
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import Neediness 1.0 as Neediness
import Printability 1.0 as Printability
import Task 1.0 as Task
import SupportGeneration 1.0 as Generation
import NativeViewportCacheFixture 1.0

Item {
    id: check
    readonly property ViewportCacheFixture fixture: ViewportCacheFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property Native.ProjectLoader supportLoader: Native.ProjectLoader {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.ProjectTasks project: Native.ProjectTasks {}
    readonly property var support: Neediness.SupportPrintabilityCache
    readonly property var seamline: Neediness.SeamlineCache
    readonly property var minima: Printability.MinimaCache
    readonly property var neediness: Neediness.NeedinessCache
    readonly property var info: Native.ProjectInfo
    readonly property var commands: Native.ProjectCommands
    readonly property var controller: Lib.AppState.cacheUpdateController
    readonly property string feature: "preform-flag-noodleFlatWallPrintabilityWarning"
    property bool previousFeature: false
    property var task
    property string phase: "initial"
    property var observed
    property var ids
    property var preparedScene
    property var supportKnobs
    property var generatedSupports
    property var replacements: ({})
    property int generatedCount: 0
    property int supportChanges: 0
    property int seamlineChanges: 0
    property int visibilityChanges: 0
    property int previousChanges: 0
    function argument(name) { const args=Qt.application.arguments; return args[args.indexOf(name)+1]; }
    function verify(value, code) { if (!value) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"viewport_cache",phase:phase,code:typeof error === "string" ? error : "qml_exception",line:typeof error === "string" ? 0 : error.lineNumber || 0,observed:observed,supportChanges:supportChanges,seamlineChanges:seamlineChanges,minimaStatus:minima.status,needinessStatus:neediness.status}));
        Qt.exit(1);
    }
    Binding { target:check.minima; property:"scene"; value:check.info.scene }
    Binding { target:check.minima; property:"enabledForMachineType"; value:true }
    Binding { target:check.neediness; property:"scene"; value:check.info.scene }
    Binding { target:check.neediness; property:"enabledForMachineType"; value:true }
    Binding { target:check.neediness; property:"knobs"; value:check.info.activeKnobs }
    Binding { target:check.neediness; property:"supportSettings"; value:Native.SupportSettingsTracker.supportSettings }
    Binding { target:check.neediness; property:"deviceTaskFactory"; value:Form4Tasks.Form4TaskFactory }

    function rows(map) { return Object.keys(map); }
    function ready(map, identifier) { return !!map[identifier]; }
    function computed() {
        const printability = minima.modelIdToResult;
        const needs = neediness.modelIdToNeedinessResult;
        const stiffness = neediness.modelIdToStiffnessShadingResult;
        for (const id of ids) {
            if (!ready(printability,id) || (!ready(needs,id) && !ready(stiffness,id))) return false;
        }
        return minima.status !== 4 && !neediness.needinessComputationRunning;
    }
    function verifyResults() {
        const records = support.modelIdToResult;
        const seamlines = seamline.modelIdToResult;
        const printability = minima.modelIdToResult;
        const needs = neediness.modelIdToNeedinessResult;
        const stiffness = neediness.modelIdToStiffnessShadingResult;
        observed = {supportIds:rows(records),seamlineIds:rows(seamlines),printabilityIds:rows(printability),needinessIds:rows(needs),stiffnessIds:rows(stiffness)};
        verify(rows(records).length === ids.length, "native_support_records");
        verify(rows(seamlines).length === 0, "lcd_skips_laser_seamline_analysis");
        for (const id of ids) {
            verify(records[id] !== undefined, "native_result_identity");
            const printed = printability[id];
            verify(printed && printed.minimaCount >= 0 && printed.cupCount >= 0 && printed.areaChangeCount >= 0, "computed_printability_data");
            const shaded = ready(needs,id) ? needs[id] : stiffness[id];
            verify(shaded && Number.isFinite(shaded.percentUnsupported) && shaded.percentUnsupported >= 0 && shaded.percentUnsupported <= 100, "computed_supportedness_data");
            verify(records[id].noodleCount >= 0 && records[id].flatWallCount >= 0, "computed_support_data");
        }
        verify(seamline.countModelsWithSeamline(info.scene.visiblePrintModelIds,seamlines) === 0 && seamline.getModelIdsWithSeamline(info.scene.visiblePrintModelIds,seamlines).length === 0, "lcd_has_no_laser_seamline");
        previousChanges = supportChanges;
        phase = "hide";
        commands.oneOff_setSelectedModels([info.scene.modelIds[0]]);
        commands.hideSelectedModels();
        verify(info.scene.visiblePrintModelIds.length === 1 && supportChanges > previousChanges, "cache_tracks_hidden_models");
        previousChanges = supportChanges;
        phase = "show";
        commands.setHiddenModels([]);
        verify(info.scene.visiblePrintModelIds.length === 2 && supportChanges > previousChanges, "cache_tracks_shown_models");
        previousChanges = supportChanges;
        phase = "delete";
        commands.oneOff_selectAllModels();
        commands.deleteSelectedModels();
        verify(info.scene.modelCount === 0 && supportChanges > previousChanges && rows(support.modelIdToResult).length === 0 && support.inScopeCountForVisibleModels === 0, "cache_tracks_deleted_models");
        phase = "clear_render";
        verify(project.savePreview(0, argument("--test-root")+"empty.png", 0), "render_empty_scene");
        verify(rows(seamline.modelIdToResult).length === 0, "seamline_clears_after_render");
        minima.enabledFromUi = false;
        neediness.enabledFromUi = false;
        Flags.DynamicManager.qml_setOverride(feature,previousFeature);
        Qt.exit(0);
    }
    function renderAndAnalyze() {
        phase = "render";
        verify(project.savePreview(0,argument("--test-root")+"supported.png",1), "render_supported_scene");
        minima.enabledFromUi = true;
        minima.supportednessShadingVisibility = true;
        neediness.enabledFromUi = true;
        neediness.supportednessShadingVisibility = true;
        phase = "compute";
        poll.start();
    }
    function generateNextSupports() {
        if (generatedCount === ids.length) {
            verify(supportLoader.applyPreparedSupports(preparedScene,replacements), "adopt_generated_supports");
            const result=supportLoader.prepareModelsResult();
            verify(result.length===1 && project.pushScene(result[0],"Regenerate supports"), "commit_generated_supports");
            renderAndAnalyze();
            return;
        }
        const id=ids[generatedCount];
        const model=preparedScene.qml_modelIdToModel(id);
        const factory=Generation.SupportGenerationTaskFactory;
        const contacts=factory.qml_makeContactLocationsFutureFromCurrentContactLocations(model);
        generatedSupports=factory.qml_makeFutureSupports();
        task=factory.qml_makeSupportGenerationTask(model,id,supportKnobs,contacts,generatedSupports,preparedScene);
        verify(task && contacts.isFinished, "support_generation_task");
        task.returning.connect(function(status) {
            try {
                verify(status===Task.I_Task.Succeeded && generatedSupports.isFinished && generatedSupports.data, "support_generation_failed");
                replacements[id]=generatedSupports.data;
                ++generatedCount;
                Qt.callLater(generateNextSupports);
            } catch(error) { fail(error); }
        });
        task.start();
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult() && info.scene.modelCount === 2, "load_supported_scene");
            ids = info.scene.modelIds.map(String);
            phase = "prepare_supports";
            task=supportLoader.createImportTask(argument("--source-url"));
            task.returning.connect(function(status) {
                try {
                    verify(status===Task.I_Task.Succeeded,"support_source_load");
                    const snapshots=supportLoader.prepareModelsResult();
                    verify(snapshots.length===1 && snapshots[0].modelIds.map(String).every(id=>ids.indexOf(id)>=0),"support_source_identity");
                    preparedScene=snapshots[0];
                    supportKnobs=resolver.supportKnobs(info.activePrintSetting);
                    verify(supportKnobs,"support_knobs");
                    generateNextSupports();
                } catch(error) { fail(error); }
            });task.start();
        } catch(error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(function() {
        try {
            verify(Scene.PrinterTechnology.SLA === 0 && Scene.PrinterTechnology.SLS === 1 && Scene.PrinterTechnology.Unknown === 2, "printer_technology_enums");
            verify(Scene.ExposureTechnology.Laser === 0 && Scene.ExposureTechnology.LCD === 1 && Scene.ExposureTechnology.Unknown === 2, "exposure_technology_enums");
            const root = argument("--test-root");
            for (const entry of [[support,"support"],[seamline,"seamline"],[minima,"minima"],[neediness,"neediness"],[controller,"controller"]]) verify(fixture.save(entry[0],root+entry[1]+".json"), "save_contract");
            support.resultsChanged.connect(function() { ++supportChanges; });
            seamline.seamlinesChanged.connect(function() { ++seamlineChanges; });
            seamline.visibilityChanged.connect(function() { ++visibilityChanges; });
            const visible = seamline.modelSeamlineVisibility;
            seamline.modelSeamlineVisibility = !visible;
            seamline.modelSeamlineVisibility = !visible;
            verify(visibilityChanges === 1 && seamline.modelSeamlineVisibility === !visible, "native_visibility_notifications");
            seamline.modelSeamlineVisibility = visible;
            previousFeature = Flags.DynamicManager.qml_enabled(feature);
            Flags.DynamicManager.qml_setOverride(feature,true);
            verify(Flags.DynamicManager.noodleFlatWallPrintabilityWarningEnabled, "native_feature_enabled");
            phase = "load";
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(loaded);
            task.start();
        } catch(error) { fail(error); }
    })
    Timer {
        id: poll
        interval: 50
        repeat: true
        property int ticks: 0
        onTriggered: {
            try {
                if (!computed()) {
                    if (++ticks > 3000) { stop(); observed={minima:rows(minima.modelIdToResult),neediness:rows(neediness.modelIdToNeedinessResult),stiffness:rows(neediness.modelIdToStiffnessShadingResult)}; fail("computation_timeout"); }
                    return;
                }
                stop();
                verifyResults();
            } catch(error) { stop(); fail(error); }
        }
    }
    Timer { interval:210000; running:true; onTriggered:fail("deadline") }
}
