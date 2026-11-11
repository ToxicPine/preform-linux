import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns
import NativeSupportsFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 1000
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Fixtures.SupportsFixture fixture: Fixtures.SupportsFixture {}
    property Job.SupportsStep step
    property Job.BaseJobSetupStep baseStep: step
    property var source
    property var section
    property var before
    property string baseline
    property var events: []
    property string phase: "initial"
    Columns.GridRoot {
        anchors.fill: parent
        numberOfColumns: 12
        Loader {
            id: view
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: false
            readonly property Job.BaseJobSetupStep jobSetupStepModel: check.step
            source: check.step ? check.step.sectionComponentUrl : ""
        }
    }
    function verify(condition,code) { if (!condition) throw code; }
    function expect(names,code) { verify(JSON.stringify(events) === JSON.stringify(names),code); events=[]; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_supports",phase,
            code:typeof error === "string" ? error : "qml_exception",events,factoryCode:factory.error,
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            state:step ? {currentRaft:step.raftType,currentLabel:step.includeRaftLabel,viewLabel:view.item ? find(view.item,"_labelRaftCheckBox").checked : null,rememberedLabel:view.item ? find(view.item,"_labelRaftCheckBox").valAtLastEnabledState : null,use:step.useSupports,show:step.showUseBreakawaySupports,raft:step.raftTypeDefault,label:step.includeRaftLabelDefault,internal:step.internalSupportsDefault,bundled:step.bundledSupportsDefault,breakaway:step.useBreakawaySupportsDefault,density:step.densityRange,point:step.pointSizeRange,general:step.pointSizeGeneralWarningThreshold_mm,material:step.pointSizeMaterialWarningThreshold_mm} : null}));
        Qt.exit(1);
    }
    function find(item,name) {
        if (item.objectName === name) return item;
        if (item.children) for (const child of item.children) { const found=find(child,name); if (found) return found; }
        return null;
    }
    function resetControl(item) {
        if (typeof item.resetToDefaults === "function") return item;
        if (item.children) for (const child of item.children) { const found=resetControl(child); if (found) return found; }
        return null;
    }
    function configure(profile,show) { verify(factory.configureSupportsStep(step,profile,show) && factory.error === "","supports_configured"); }
    function compareDefaults(profile) {
        const value=resolver.supportDefaults(profile);
        const provider=profile.qml_reduceToKnobs();
        const material=provider.material_Supports;
        verify(step.pointSizeRange.min === material.minimumContactDiameter_mm
            && step.pointSizeRange.max === material.maximumContactDiameter_mm
            && step.pointSizeGeneralWarningThreshold_mm === Math.fround(material.minimumContactDiameterGentleWarning_mm)
            && step.pointSizeMaterialWarningThreshold_mm === Math.fround(material.minimumContactDiameterStrongWarning_mm),"ranges_match_independent_native_knob_properties");
        verify(resolver.error === "" && JSON.stringify(factory.supportSettings(step)) === JSON.stringify(value),"complete_settings_match_native_defaults");
        verify(step.densityRange.defaultValue === value.density && step.pointSizeRange.defaultValue === value.pointSize
            && step.raftTypeDefault === value.raftType && step.includeRaftLabelDefault === value.labelRaft
            && step.internalSupportsDefault === value.internalSupports && step.bundledSupportsDefault === value.bundledSupports
            && step.useBreakawaySupportsDefault === value.useBreakawaySupports,"material_default_values_match_native");
        verify(step.densityRange.min <= step.density && step.densityRange.max >= step.density
            && step.pointSizeRange.min <= step.touchtipSize_mm && step.pointSizeRange.max >= step.touchtipSize_mm
            && step.pointSizeGeneralWarningThreshold_mm >= step.pointSizeRange.min
            && step.pointSizeMaterialWarningThreshold_mm >= step.pointSizeRange.min,"material_ranges_and_thresholds");
    }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            source=Native.ProjectInfo.activePrintSetting;
            baseline=JSON.stringify(source.qml_reduceToKnobs().getKeyValuePairs());
            step=factory.supportsStep(6);
            verify(step && baseStep && factory.error === "","typed_supports_step");
            const args=Qt.application.arguments;
            const root=args[args.indexOf("--test-root")+1];
            verify(fixture.save(step,root+"step.json"),"original_contract_saved");
            verify(baseStep.visible && baseStep.canBeHalfWidth && baseStep.stepNumber === 6 && baseStep.section === 2
                && baseStep.shortTitle === "Supports" && baseStep.title === "Supports"
                && baseStep.description === "Automatically support parts according to your preferences."
                && baseStep.learnMoreLinkUrl === "" && baseStep.linkText === "" && baseStep.linkTooltipText === ""
                && baseStep.notifications.length === 0,"original_base_fields");
            verify(step.useSupports && !step.showUseBreakawaySupports && step.densityRange.min === undefined
                && step.raftTypeDefault === 0 && step.includeRaftLabelDefault && step.internalSupportsDefault
                && step.bundledSupportsDefault && !step.useBreakawaySupportsDefault
                && step.pointSizeGeneralWarningThreshold_mm === 0 && step.pointSizeMaterialWarningThreshold_mm === 0,"unconfigured_defaults");
            section=factory.section("Model Settings",[step]);
            verify(section.summaryText === "","constructor_leaves_summary_empty");
            step.settingsChanged.connect(()=>events.push("settings"));
            step.defaultsChanged.connect(()=>events.push("defaults"));
            configure(source,false);
            verify(events[events.length-1] === "defaults","material_initializes_defaults_after_settings"); events=[];
            compareDefaults(source);
            configure(source,false); expect([],"repeated_configuration_is_silent");
            before=factory.supportSettings(step);
            phase="edits";
            step.useSupports=false; expect(["settings"],"disabled_once");
            verify(section.summaryText === "No Supports" && Object.keys(factory.supportSettings(step)).length === 0,"disabled_optional_is_absent");
            step.useSupports=false; expect([],"disabled_repeat_is_silent");
            step.density=1.23; expect(["settings"],"density_changes_while_disabled");
            verify(step.density === Math.fround(1.23),"density_rounds_through_float");
            step.density=1.23; expect([],"density_float_repeat_is_silent");
            step.touchtipSize_mm=0.73; expect(["settings"],"point_size_change");
            step.touchtipSize_mm=0.73+Number.EPSILON/2; expect([],"point_size_machine_epsilon_comparison");
            step.internalSupports=!step.internalSupports; expect(["settings"],"internal_setting");
            step.bundledSupports=!step.bundledSupports; expect(["settings"],"bundled_setting");
            step.includeRaftLabel=!step.includeRaftLabel; expect(["settings"],"label_setting");
            step.useBreakawaySupports=!step.useBreakawaySupports; expect(["settings"],"breakaway_setting");
            step.raftType=1; expect(["settings"],"raft_setting");
            verify(section.summaryText === "No Supports","disabled_summary_independent_of_raft");
            step.useSupports=true; expect(["settings"],"enabled_once");
            verify(section.summaryText === "Mini Rafts","mini_raft_summary");
            step.raftType=2; expect(["settings"],"no_raft_setting");
            verify(section.summaryText === "No Raft","no_raft_summary");
            const edited=factory.supportSettings(step);
            for (const key of Object.keys(before)) if (!["density","pointSize","labelRaft","internalSupports","bundledSupports","useBreakawaySupports","raftType"].includes(key))
                verify(JSON.stringify(edited[key]) === JSON.stringify(before[key]),"hidden_native_setting_preserved_"+key);
            phase="changed_material_defaults";
            const custom=source.qml_copyAndMakeCustom();
            verify(fixture.density(custom,1.35),"native_material_density_changed");
            step.useSupports=false; events=[];
            configure(custom,true);
            verify(!step.useSupports && Object.keys(factory.supportSettings(step)).length === 0,"material_change_preserves_disabled_state");
            verify(events.includes("defaults"),"density_only_defaults_change_notifies"); events=[];
            step.useSupports=true; events=[];
            compareDefaults(custom);
            configure(custom,true); expect([],"changed_defaults_repeat_is_silent");
            verify(step.showUseBreakawaySupports,"breakaway_visibility");
            verify(JSON.stringify(source.qml_reduceToKnobs().getKeyValuePairs()) === baseline,"scene_profile_unchanged");
            phase="original_view";
            view.active=true;
            Qt.callLater(checkView);
        } catch(error) { fail(error); }
    });
    function checkView() {
        try {
            verify(view.status === Loader.Ready && view.item && view.item.supportsStep === step,"original_supports_view_loaded");
            const toggle=find(view.item,"_presetUseSupportsToggle");
            const density=find(view.item,"_densitySpinBox");
            const point=find(view.item,"_pointSizeSpinBox");
            const raft=find(view.item,"_raftTypeComboBox");
            verify(toggle && density && point && raft && toggle.checked && density.value > 1.34
                && density.from === step.densityRange.min && density.to === step.densityRange.max
                && point.from === step.pointSizeRange.min && point.to === step.pointSizeRange.max,"original_controls_bound_to_native_ranges");
            density.value=1.5; density.valueModified();
            point.value=0.75; point.valueModified();
            verify(step.density === 1.5 && step.touchtipSize_mm === 0.75,"original_spinbox_edits_roundtrip");
            toggle.checked=false;
            verify(!step.useSupports && !density.enabled && section.summaryText === "No Supports","original_toggle_disables_controls");
            toggle.checked=true;
            raft.currentIndex=1;
            Qt.callLater(checkRaft);
        } catch(error) { fail(error); }
    }
    function checkRaft() {
        try {
            const label=find(view.item,"_labelRaftCheckBox");
            verify(step.raftType === 1 && !label.checked && !label.enabled && !step.includeRaftLabel,"raft_transition_disables_label");
            find(view.item,"_raftTypeComboBox").currentIndex=0;
            Qt.callLater(finish);
        } catch(error) { fail(error); }
    }
    function finish() {
        try {
            verify(step.raftType === 0 && find(view.item,"_labelRaftCheckBox").enabled && step.includeRaftLabel && find(view.item,"_labelRaftCheckBox").checked,"original_raft_control_roundtrip");
            const control=resetControl(view.item);
            verify(control,"original_reset_control");
            control.resetToDefaults();
            verify(step.density === Math.fround(step.densityRange.defaultValue)
                && step.touchtipSize_mm === step.pointSizeRange.defaultValue
                && step.raftType === step.raftTypeDefault && step.internalSupports === step.internalSupportsDefault
                && step.bundledSupports === step.bundledSupportsDefault && step.includeRaftLabel === step.includeRaftLabelDefault
                && step.useBreakawaySupports === step.useBreakawaySupportsDefault,"original_reset_uses_latest_material_defaults");
            verify(JSON.stringify(source.qml_reduceToKnobs().getKeyValuePairs()) === baseline,"view_does_not_change_active_scene");
            Qt.exit(0);
        } catch(error) { fail(error); }
    }
}
