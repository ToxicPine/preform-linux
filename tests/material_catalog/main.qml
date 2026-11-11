import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.MaterialCostRegistry registry: Native.MaterialCostRegistry {}
    property int rows: 0
    property int sla: 0
    property int sls: 0
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        try {
            const catalog = registry.qml_materials();
            rows = catalog.length;
            verify(rows > 26, "full_native_catalog");
            let previous = "";
            let positiveRefresh = false;
            for (const row of catalog) {
                verify(row.length === 3 && typeof row[0] === "string" && row[0] > previous,
                    "unique_sorted_codes");
                previous = row[0];
                verify(Number.isFinite(row[2]) && row[2] >= 0 && row[2] <= 100,
                    "refresh_range");
                verify(registry.isSLAMaterial(row[0]) === (row[1] === "sla")
                    && registry.isSLSMaterial(row[0]) === (row[1] === "sls"),
                    "technology_classification");
                if (row[1] === "sla") {
                    sla += 1;
                    verify(row[2] === 0, "sla_refresh");
                } else {
                    verify(row[1] === "sls", "unknown_technology");
                    sls += 1;
                    positiveRefresh = positiveRefresh || row[2] > 0;
                }
            }
            verify(sla > 0 && sls > 0 && positiveRefresh, "native_sla_sls_defaults");
            verify(registry.isSLAMaterial("FLGPBK05")
                && !registry.isSLSMaterial("FLGPBK05"), "known_form4_material");
            verify(!registry.isSLAMaterial("not-a-material")
                && !registry.isSLSMaterial("not-a-material"), "unknown_material");
            verify(JSON.stringify(registry.qml_materials()) === JSON.stringify(catalog),
                "stable_catalog_snapshot");
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event: "test_failure", case: "material_catalog",
                code: typeof error === "string" ? error : "qml_exception",
                line: typeof error === "string" ? 0 : error.lineNumber || 0,
                rows: rows, sla: sla, sls: sls}));
            Qt.exit(1);
        }
    }
}
