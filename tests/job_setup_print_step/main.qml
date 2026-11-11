import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import PrintSettings 1.0 as Settings
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns

Window {
    id: check
    width: 1200
    height: 1100
    visible: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component ownerFactory: Component { Native.JobSetupStepFactory {} }
    readonly property var resin: ({machine_type_id: "FORM-4-0", required_capabilities: [], versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.1})
    readonly property var powder: ({machine_type_id: "FS30-1-0", required_capabilities: [], versioned_material_code: "FLP12W01", layer_thickness_mm: 0.11})
    // Explicit capability fixtures exercise the supplied-policy contract. They
    // do not claim to discover these capabilities from a physical printer.
    readonly property var initialConfig: ({seamline_supported: true, minimize_seamline: true,
        job_label_supported: false, job_label_enabled: false, bp2_supported: true, bp2_optimized: false,
        timelapse_supported: true, timelapse_enabled: false, show_descriptions: true, download_url: ""})
    property Job.PrintSettingsStep step
    property Job.BaseJobSetupStep baseStep: step
    property Job.GenericJobSetupSelectionModel oldProfiles
    property Job.GenericJobSetupSelectionModel oldSeamline
    property Job.PrintSettingsStep ownedStep
    property Job.JobSetupCardModel ownedCard
    property var source
    property string activeId
    property string dashboardRequest: ""
    property int editorRequests: 0
    property int timelapseChanges: 0
    property int bp2Changes: 0
    property int jobLabelChanges: 0
    property int phase: 0
    Columns.GridRoot {
        id: capture
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: section
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: check.step !== null
            readonly property Job.BaseJobSetupStep jobSetupStepModel: check.step
            source: check.step ? check.step.sectionComponentUrl : ""
        }
    }
    Connections {
        target: check.step
        function onRequestDashboardView(url) { check.dashboardRequest = url; }
        function onRequestOpenPrintSettingsEditor() { ++check.editorRequests; }
        function onTimelapseEnabledChanged() { ++check.timelapseChanges; }
        function onBp2OptimizedChanged() { ++check.bp2Changes; }
        function onJobLabelEnabledChanged() { ++check.jobLabelChanges; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_step",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, loaderStatus: section.status,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function named(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children) { const found = named(child, name); if (found) return found; }
        return null;
    }
    function visibleTexts(item, result) {
        if (item.visible && item.opacity > 0 && typeof item.text === "string") result.push(item.text);
        for (const child of item.children) visibleTexts(child, result);
    }
    function button(item, text) {
        if (item.text === text && typeof item.clicked === "function" && item.visible) return item;
        for (const child of item.children) { const found = button(child, text); if (found) return found; }
        return null;
    }
    function hasCard(item, card) {
        if (item.cardModel === card) return true;
        for (const child of item.children) if (hasCard(child, card)) return true;
        return false;
    }
    function visual(item, card) {
        if (typeof item.clicked === "function" && typeof item.selected === "boolean" && hasCard(item, card)) return item;
        for (const child of item.children) { const found = visual(child, card); if (found) return found; }
        return null;
    }
    function flags(profile) { return profile.qml_reduceToKnobs().getKeyValuePairs(); }
    function toPowder() {
        oldProfiles = step.printSettingSelectionModel;
        oldSeamline = step.seamlineSelectionModel;
        const config = Object.assign({}, initialConfig, {seamline_supported: false, bp2_supported: false,
            job_label_supported: true, timelapse_supported: false});
        verify(factory.configurePrintSettings(step, powder, null, config, 5) && factory.error === "", "powder_configuration");
        verify(step.learnMoreLinkUrl === "https://formlabs.com/r/choosing-print-settings-sls/"
            && step.description.includes("Legacy print settings may be removed") && step.jobLabelSupported,
            "upstream_powder_metadata");
        const before = step.timelapseEnabled;
        const count = timelapseChanges;
        step.timelapseEnabled = !before;
        verify(step.timelapseEnabled === before && timelapseChanges === count, "unsupported_timelapse_write_is_ignored");
        verify(oldProfiles.cardList.length > 0 && oldSeamline.cardList.length === 2,
            "transition_retains_old_models");
        phase = 1;
        settle.start();
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            source = resolver.resolve(resin);
            verify(source, "native_source_profile");
            step = factory.printSettings(resin, source, initialConfig, 4);
            verify(step && baseStep && factory.error === "", "typed_print_settings_step");
            verify(step.visible && step.canBeHalfWidth && step.stepNumber === 4 && step.section === 1
                && step.shortTitle === "Print Settings" && step.title === "Choose Print Settings"
                && step.description === "Print settings control print speed, support tip shape, and other aspects of print performance."
                && step.linkText === "Create or Import Custom Print Setting"
                && step.linkTooltipText === "Open the Print Settings Editor."
                && step.learnMoreLinkUrl === "https://formlabs.com/r/choosing-print-settings-sla/",
                "upstream_step_metadata");
            verify(step.printSettingSelectionModel.cardList.length > 0 && step.seamlineSelectionModel.cardList.length === 2,
                "valid_initial_selection_models");
            const original = step.printSettingSelectionModel;
            const invalid = Object.assign({}, initialConfig, {timelapse_enabled: "true"});
            verify(!factory.configurePrintSettings(step, resin, source, invalid, 4)
                && factory.error === "InvalidPrintSettingsConfiguration" && step.printSettingSelectionModel === original,
                "invalid_policy_preserves_state");
            verify(factory.updatedPrintSetting(null) === null && factory.error === "ExpectedPrintSettingsStep",
                "reject_invalid_step_result_request");
            step.linkActionTriggered();
            verify(editorRequests === 1, "base_link_requests_print_editor");
            const owner = ownerFactory.createObject(check);
            ownedStep = owner.printSettings(resin, source, initialConfig, 1);
            ownedCard = ownedStep.timelapseSettingCard;
            owner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 450
        onTriggered: {
            try {
                check.verify(section.status === Loader.Ready && section.item && section.item.implicitHeight > 0,
                    "original_full_step_component_loaded");
                if (check.phase === 0) {
                    check.verify(check.ownedStep === null && check.ownedCard === null, "owned_step_and_cards_destroyed");
                    const time = check.named(section.item, "_timelapseSettingSwitch");
                    const bp2 = check.named(section.item, "_formAutoSettingSwitch");
                    check.verify(time && time.visible && bp2 && bp2.visible && !time.checked && !bp2.checked,
                        "original_switches_initialized");
                    time.toggle();
                    bp2.toggle();
                    check.verify(check.step.timelapseEnabled && check.step.bp2Optimized
                        && check.timelapseChanges === 1 && check.bp2Changes === 1, "original_two_way_switch_binding");
                    check.step.timelapseEnabled = true;
                    check.verify(check.timelapseChanges === 1, "repeat_switch_value_has_no_notification");
                    const center = check.visual(section.item, check.step.seamlineSelectionModel.cardList[1]);
                    check.verify(center && center.width > 0 && center.height > 0, "original_seamline_card_geometry");
                    center.clicked();
                    check.verify(center.selected
                        && !check.visual(section.item, check.step.seamlineSelectionModel.cardList[0]).selected,
                        "original_seamline_selection_indicator");
                    const updated = check.factory.updatedPrintSetting(check.step);
                    check.verify(updated && check.factory.error === ""
                        && check.flags(updated).Form4_Print.camera_timelapseVideo_enabled === true
                        && check.flags(updated).Daguerre_Print.senior_modelGalvoAssignment_enabled === false
                        && check.flags(updated).Material_Supports.raftThickness_mm === 3.0,
                        "step_returns_effective_native_options");
                    check.verify(check.source.qml_equalTo(Settings.Registry.qml_findPrintSetting(check.source.id)),
                        "step_update_preserves_registry");
                    const args = Qt.application.arguments;
                    const output = args.indexOf("--screenshot");
                    if (output >= 0) {
                        check.verify(output + 1 < args.length, "missing_screenshot_path");
                        captureFrame.start();
                    } else check.toPowder();
                } else if (check.phase === 1) {
                    const job = check.named(section.item, "_jobLabelSwitch");
                    check.verify(job && job.visible, "original_job_label_switch_visible");
                    job.toggle();
                    check.verify(check.step.jobLabelEnabled && check.jobLabelChanges === 1, "job_label_two_way_binding");
                    const excluded = Object.assign({}, check.powder, {versioned_material_code: "FLPLPG01"});
                    const config = Object.assign({}, check.initialConfig, {job_label_supported: true});
                    check.verify(check.factory.configurePrintSettings(check.step, excluded, null, config, 5)
                        && !check.step.jobLabelSupported, "native_material_excludes_job_label");
                    const color = Object.assign({}, check.resin, {versioned_material_code: "FLGPCO05"});
                    config.download_url = "https://example.invalid/#colorable-resin/FLGPCO05/test";
                    check.verify(check.factory.configurePrintSettings(check.step, color, null, config, 6)
                        && check.step.downloadPrintSettingsUrl.toString() === config.download_url, "color_download_policy_input");
                    check.phase = 2;
                    settle.start();
                } else if (check.phase === 2) {
                    const download = check.button(section.item, "Download");
                    check.verify(download, "original_color_download_button");
                    download.clicked();
                    check.verify(check.dashboardRequest === check.step.downloadPrintSettingsUrl.toString(),
                        "original_button_forwards_dashboard_request");
                    const empty = Object.assign({}, check.resin, {versioned_material_code: "FLXXXX99"});
                    check.verify(check.factory.configurePrintSettings(check.step, empty, null, check.initialConfig, 7),
                        "empty_native_profile_context");
                    check.verify(check.step.printSettingSelectionModel.cardList.length === 0
                        && check.factory.updatedPrintSetting(check.step) === null, "empty_step_has_no_native_result");
                    check.phase = 3;
                    settle.start();
                } else {
                    const texts = [];
                    check.visibleTexts(section.item, texts);
                    check.verify(texts.some(value => value.startsWith("No Print Settings are available."))
                        && texts.includes("Print Settings Editor."), "original_empty_state_and_editor_link");
                    check.verify(String(Native.ProjectInfo.activePrintSetting.id) === check.activeId,
                        "step_actions_preserve_active_scene");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer {
        id: captureFrame
        interval: 300
        onTriggered: {
            try {
                const args = Qt.application.arguments;
                const output = args.indexOf("--screenshot");
                check.verify(capture.grabToImage(result => {
                    try { check.verify(result.saveToFile(args[output + 1]), "screenshot_save"); check.toPowder(); }
                    catch (error) { check.fail(error); }
                }), "screenshot_capture");
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
