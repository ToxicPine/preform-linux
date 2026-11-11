import QtQml
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.JobSetupSelectionFactory factory: Native.JobSetupSelectionFactory {}
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_print_options_form3l",
            code: typeof error === "string" ? error : "qml_exception", factoryCode: factory.error,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function flags(profile) { return profile.qml_reduceToKnobs().getKeyValuePairs(); }
    onTriggered: {
        try {
            const activeId = String(Native.ProjectInfo.activePrintSetting.id);
            let machine = null;
            for (const value of Plugins.Manager.machineTypes) {
                const metadata = Plugins.Manager.qml_getMachineTypeMetadata(value);
                const id = resolver.machineIdentifier(value);
                if (metadata.longPrettyMachineType.startsWith("Form 3L") && id.required_capabilities.length === 0)
                    machine = value;
            }
            verify(machine, "native_dual_lpu_machine");
            const candidates = resolver.availableProfiles(machine).filter(value => value.source === 0 && !value.isAdaptiveThickness);
            verify(candidates.length > 0 && resolver.error === "", "native_form3l_profiles");
            const source = Settings.Registry.qml_findPrintSetting(candidates[0].id);
            verify(source && source.qml_supportsMachineTypeModel(machine), "native_form3l_source");
            const before = flags(source);
            const model = factory.seamline(false);
            const centered = factory.applyPrintOptions(source, model, null);
            verify(centered && factory.error === "" && flags(centered).Daguerre_Print.senior_modelGalvoAssignment_enabled === false,
                "native_form3l_center_mode");
            model.qml_selectCard(model.cardList[0]);
            const minimized = factory.applyPrintOptions(centered, model, null);
            verify(minimized && flags(minimized).Daguerre_Print.senior_modelGalvoAssignment_enabled === true
                && flags(centered).Daguerre_Print.senior_modelGalvoAssignment_enabled === false,
                "native_form3l_minimize_mode");
            verify(flags(minimized).Form4_Print.camera_timelapseVideo_enabled === before.Form4_Print.camera_timelapseVideo_enabled,
                "form3l_does_not_change_timelapse");
            verify(JSON.stringify(flags(source)) === JSON.stringify(before)
                && source.qml_equalTo(Settings.Registry.qml_findPrintSetting(source.id)), "form3l_source_is_unchanged");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId, "form3l_options_preserve_active_scene");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
