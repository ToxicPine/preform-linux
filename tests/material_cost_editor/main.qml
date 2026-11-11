import QtQml
import QtQml.Models
import QtCore as QtCore
import LibPreForm.Native 1.0 as Native
import PartCostEstimation 1.0 as Costs

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.MaterialCostRegistry registry: Native.MaterialCostRegistry {}
    readonly property Costs.MaterialCostSettingsListModel model: Costs.MaterialCostSettingsListModel {
        registry: check.registry
    }
    readonly property Costs.MaterialCostSettingsListModel peer: Costs.MaterialCostSettingsListModel {
        registry: check.registry
    }
    readonly property QtCore.Settings saved: QtCore.Settings { category: "MaterialCostRegistry" }
    readonly property Instantiator delegates: Instantiator {
        model: check.model
        delegate: QtObject { required property string materialCostSettingName }
    }
    readonly property Component registryFactory: Component { Native.MaterialCostRegistry {} }
    property var temporaryRegistry
    property int phase: 0
    property int notifications: 0
    property int cleanups: 0
    readonly property Component modelFactory: Component {
        Costs.MaterialCostSettingsListModel {
            Component.onDestruction: check.cleanups += 1
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "material_cost_editor",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            line: typeof error === "string" ? 0 : error.lineNumber || 0,
            rows: model.rowCount(), dirty: model.isApplyButtonEnabled,
            notifications: notifications, cleanups: cleanups}));
        Qt.exit(1);
    }
    onTriggered: {
        try {
            const catalog = registry.qml_materials();
            const row = catalog.findIndex(value => value[0] === "FLGPBK05");
            const sls = catalog.findIndex(value => value[1] === "sls" && value[2] > 0);
            verify(row >= 0 && sls >= 0 && model.rowCount() === catalog.length,
                "native_material_rows");
            const index = model.index(row, 0);
            const powder = model.index(sls, 0);
            verify(model.data(index, 257) === "FLGPBK05" && model.data(index, 258) == null
                && model.data(index, 259) === "0.00" && !model.isApplyButtonEnabled,
                "initial_roles");
            verify(delegates.count === catalog.length
                && delegates.objectAt(row).materialCostSettingName === "FLGPBK05",
                "named_qt_roles");
            verify(model.rowCount(index) === 0 && model.data(model.index(-1, 0), 257) == null
                && !model.setData(peer.index(row, 0), 100, 258), "model_index_validation");
            model.modelDataUpdated.connect(() => { notifications += 1; });
            phase = 1;
            verify(model.setData(index, "149.99", 258) && model.isApplyButtonEnabled
                && model.data(index, 258) === "149.99" && peer.data(peer.index(row, 0), 258) == null,
                "staged_cost");
            saved.sync();
            verify(saved.value("persistentMaterialCostData", "") === "", "unapplied_price_persisted");
            verify(!model.setData(index, "149.99", 258) && !model.setData(index, -1, 258)
                && !model.setData(index, "invalid", 258) && !model.setData(index, Infinity, 258)
                && !model.setData(index, 1, 257) && !model.setData(powder, 101, 259),
                "invalid_or_unchanged_edit");
            model.qml_resetCostField("FLGPBK05");
            verify(!model.isApplyButtonEnabled && model.data(index, 258) == null,
                "reset_missing_price");
            const originalRefresh = model.data(powder, 259);
            verify(model.setData(powder, "1.25", 259) && model.isApplyButtonEnabled,
                "staged_refresh");
            model.qml_resetRefreshRateField(catalog[sls][0]);
            verify(model.data(powder, 259) === originalRefresh && !model.isApplyButtonEnabled,
                "reset_refresh");
            verify(model.setData(index, 0, 258) && model.isApplyButtonEnabled,
                "zero_differs_from_missing");
            model.qml_clearAllUpdates();
            verify(!model.isApplyButtonEnabled && model.data(model.index(row, 0), 258) == null,
                "discard_edits");
            phase = 2;
            verify(model.setData(model.index(row, 0), 149.99, 258), "prepare_apply");
            model.qml_applyAllMaterialCostSettingUpdates();
            verify(!model.isApplyButtonEnabled && peer.data(peer.index(row, 0), 258) === "149.99",
                "apply_publishes_to_other_model");
            saved.sync();
            const stored = JSON.parse(saved.value("persistentMaterialCostData"));
            verify(stored.materialCostDataEntries.length === catalog.length,
                "persist_full_catalog");
            const price = stored.materialCostDataEntries.find(value => value.versionedMaterialCode === "FLGPBK05");
            verify(price.cost_per_mass === 149.99 && price.material_refresh_rate_default_pct === 0,
                "persist_price_units");
            verify(stored.materialCostDataEntries.some(value => value.cost_per_mass === undefined),
                "omit_missing_prices");
            verify(model.setData(model.index(row, 0), 12, 258), "edit_saved_price");
            model.qml_resetCostField("FLGPBK05");
            verify(!model.isApplyButtonEnabled && model.data(model.index(row, 0), 258) === "149.99",
                "reset_to_saved_price");
            phase = 3;
            temporaryRegistry = registryFactory.createObject(check);
            verify(temporaryRegistry, "new_registry");
            peer.registry = temporaryRegistry;
            verify(peer.data(peer.index(row, 0), 258) === "149.99", "fresh_registry_reads_saved_price");
            const disposable = modelFactory.createObject(check, {registry: temporaryRegistry});
            verify(disposable && disposable.rowCount() === catalog.length, "dynamic_list_model");
            disposable.destroy();
            temporaryRegistry.destroy();
            temporaryRegistry = null;
            settle.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer settle: Timer {
        interval: 30
        onTriggered: {
            try {
                verify(peer.registry === null && peer.rowCount() === 0
                    && !peer.isApplyButtonEnabled, "registry_destruction_clears_model");
                verify(cleanups === 1, "qml_list_model_destruction_handler");
                verify(notifications >= 8, "model_update_notifications");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
