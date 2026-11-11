import QtQml
import Common.Native 1.0 as CommonNative
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import PrintSettings 1.0 as Settings
import Task 1.0 as Task

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property CommonNative.StringResult storeMessage: CommonNative.StringResult {}
    property var task
    property var custom
    property var machine
    property var original
    property var orderedBefore
    readonly property var identifier: ({machine_type_id: "FORM-4-0", required_capabilities: [],
        versioned_material_code: "FLGPBK05", layer_thickness_mm: 0.025})
    property string activeId
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "print_setting_catalog_custom",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function stored(status) {
        try {
            phase = 2;
            verify(status === Task.I_Task.Succeeded && storeMessage.data === "", "store_custom_setting");
            const profiles = resolver.availableProfiles(machine);
            verify(profiles.length === original.length + 1 && resolver.error === "", "custom_catalog_refresh");
            const matches = profiles.filter(value => String(value.id) === String(custom.id));
            verify(matches.length === 1 && matches[0].source === 1 && matches[0].name === "Catalog λ"
                && matches[0].description === "Custom catalog fixture", "custom_choice_metadata");
            const ordered = resolver.sortedProfiles(identifier);
            verify(resolver.error === "" && ordered.length === orderedBefore.length + 1,
                "custom_native_order_refresh");
            verify(ordered.filter(value => String(value.id) === String(custom.id)).length === 1,
                "custom_setting_in_native_order");
            verify(JSON.stringify(ordered.filter(value => String(value.id) !== String(custom.id))
                .map(value => String(value.id))) === JSON.stringify(orderedBefore.map(value => String(value.id))),
                "custom_preserves_existing_native_order");
            verify(original.every(value => String(value.id) !== String(custom.id)), "old_catalog_snapshot_unchanged");
            const retained = matches[0];
            custom.name = "Changed local wrapper";
            verify(retained.name === "Catalog λ", "custom_snapshot_owns_metadata");
            verify(String(Native.ProjectInfo.activePrintSetting.id) === activeId,
                "custom_catalog_preserves_active_selection");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            activeId = String(Native.ProjectInfo.activePrintSetting.id);
            const machines = Plugins.Manager.machineTypes;
            for (let i = 0; i < machines.length; ++i) {
                const id = resolver.machineIdentifier(machines[i]);
                if (id.machine_type_id === "FORM-4-0" && id.required_capabilities.length === 0)
                    machine = machines[i];
            }
            verify(machine, "native_machine_model");
            original = resolver.availableProfiles(machine);
            verify(original.length > 0 && resolver.error === "", "initial_catalog");
            orderedBefore = resolver.sortedProfiles(identifier);
            verify(orderedBefore.length > 0 && resolver.error === "", "initial_native_order");
            const profile = resolver.resolve(identifier);
            verify(profile, "native_source_profile");
            custom = profile.qml_copyAndMakeCustom();
            verify(custom && String(custom.id) !== String(profile.id), "native_custom_copy");
            custom.name = "Catalog λ";
            custom.description = "Custom catalog fixture";
            phase = 1;
            task = Settings.Registry.qml_makeStoreOrReplaceCustomPrintSettingTask(custom, storeMessage);
            verify(task, "custom_store_task");
            task.returning.connect(stored);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
