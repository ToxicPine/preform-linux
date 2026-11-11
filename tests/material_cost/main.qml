import QtQml
import QtCore as QtCore
import LibPreForm.Native 1.0 as Native
import PartCostEstimation 1.0 as Costs
import Task 1.0 as Task
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property QtCore.Settings saved: QtCore.Settings {
        category: "MaterialCostRegistry"
        property string persistentMaterialCostData: ""
    }
    readonly property Costs.MaterialCostCalculator calculator: Costs.MaterialCostCalculator {
        registry: Costs.Registry
        scene: Native.ProjectInfo.scene
    }
    readonly property Costs.MaterialCostSettingsListModel editor: Costs.MaterialCostSettingsListModel {
        registry: Costs.Registry
    }
    property var task
    property int phase: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        const metadata = Plugins.Manager.qml_getMachineTypeMetadataWithMachineTypeId(calculator.scene.machineTypeIdString);
        console.error(JSON.stringify({event: "test_failure", case: "material_cost_scene",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            part: calculator.partCost, support: calculator.costOfExcessMaterial,
            total: calculator.totalPrintCost,
            modelsVolume: calculator.scene.visibleModelsVolume_withoutSupports_mm3,
            totalVolume: calculator.scene.visibleModelsVolume_withSupports_mm3,
            material: calculator.scene.material_SceneKnobs.identifier_materialCode,
            machine: calculator.scene.machineTypeIdString,
            sla: metadata.isSLAOrUnknown, sls: metadata.isSLSOrUnknown,
            saved: saved.persistentMaterialCostData,
            stored: saved.value("persistentMaterialCostData")}));
        Qt.exit(1);
    }
    function setPrice(value) {
        const code = calculator.scene.material_SceneKnobs.identifier_materialCode;
        if (value !== undefined) {
            for (let row = 0; row < editor.rowCount(); ++row) {
                const index = editor.index(row, 0);
                if (editor.data(index, 257) !== code) continue;
                verify(editor.setData(index, value, 258) && editor.isApplyButtonEnabled,
                    "stage_scene_price");
                editor.qml_applyAllMaterialCostSettingUpdates();
                verify(!editor.isApplyButtonEnabled, "apply_scene_price");
                return;
            }
            throw "scene_material_missing_from_editor";
        }
        const entry = {versionedMaterialCode: code, material_refresh_rate_default_pct: 0};
        saved.persistentMaterialCostData = JSON.stringify({materialCostDataEntries: [entry]});
        saved.setValue("persistentMaterialCostData", saved.persistentMaterialCostData);
        saved.sync();
        Costs.Registry.qml_reload();
    }
    function later(callback) {
        Qt.callLater(function() {
            try { callback(); } catch (error) { fail(error); }
        });
    }
    function loaded(status) {
        try {
            verify(status === Task.I_Task.Succeeded && loader.applyResult(), "fixture_load");
            verify(calculator.scene.haveSupportsModelIds.length === 1, "fixture_supports");
            phase = 1;
            setPrice(120);
            later(function() {
                const scene = calculator.scene;
                const model = scene.visibleModelsVolume_withoutSupports_mm3;
                const total = scene.visibleModelsVolume_withSupports_mm3;
                verify(total > model && model > 0, "native_support_volume");
                // The larger price makes this small fixture's separate model
                // and support values visible after two-decimal formatting.
                setPrice(120000);
                later(function() {
                    verify(calculator.partCost === (model / 1000000 * 120000).toFixed(2), "part_cost");
                    verify(calculator.costOfExcessMaterial === ((total - model) / 1000000 * 120000).toFixed(2), "support_cost");
                    verify(calculator.totalPrintCost === (total / 1000000 * 120000).toFixed(2), "total_cost");
                    verify(calculator.costOfVisibleSelectedModels ===
                        (scene.visibleSelectedModelsVolume_withSupports_mm3 / 1000000 * 120000).toFixed(2), "selected_cost");
                    phase = 2;
                    setPrice(0);
                    later(function() {
                        verify(calculator.totalPrintCost === "0.00", "zero_price");
                        setPrice(undefined);
                        later(function() {
                            verify(calculator.totalPrintCost === "" && calculator.partCost === "", "missing_price");
                            saved.persistentMaterialCostData = "{broken";
                            saved.setValue("persistentMaterialCostData", saved.persistentMaterialCostData);
                            saved.sync();
                            Costs.Registry.qml_reload();
                            later(function() {
                                verify(calculator.totalPrintCost === "", "invalid_saved_price");
                                Qt.exit(0);
                            });
                        });
                    });
                });
            });
        } catch (error) { fail(error); }
    }
    onTriggered: {
        try {
            const args = Qt.application.arguments;
            task = loader.createTask(args[args.indexOf("--source-url") + 1]);
            verify(task, "load_task");
            task.returning.connect(loaded);
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: check.fail("timeout")
    }
}
