import QtQml
import PrintSettings.Fields 1.0 as Fields
import LibPreForm.Native 1.0 as Native
import NativeEditorFieldsFixture 1.0 as Fixtures

Timer {
    id: check
    running: true
    interval: 1
    readonly property Fields.FieldsListModel model: Fields.FieldsListModel {}
    readonly property Fields.FieldsSortFilterProxyModel proxy: Fields.FieldsSortFilterProxyModel { sourceModel: check.model }
    readonly property Fields.QmlTableFieldModel table: Fields.QmlTableFieldModel {}
    readonly property Fixtures.FieldFixture fixture: Fixtures.FieldFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property string phase: "initial"
    property var diagnostic
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_fields",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0, diagnostic}));
        Qt.exit(1);
    }
    function path(name) {
        const args = Qt.application.arguments;
        return args[args.indexOf("--test-root") + 1] + name;
    }
    onTriggered: {
        try {
            for (const pair of [[model,"FieldsListModel"],[proxy,"FieldsSortFilterProxyModel"],[table,"QmlTableFieldModel"]])
                verify(fixture.save(pair[0], path(pair[1] + ".json")), "original_contract_saved");
            verify(model.fields.length === 0 && !model.canUndo && !model.canRedo
                && fixture.rows(model).length === 0 && fixture.rows(proxy).length === 0,
                "empty_native_field_model");
            phase = "profile_fields";
            const stock = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            verify(stock && resolver.error === "", "native_profile_resolved");
            const profile = stock.qml_copyAndMakeCustom();
            model.fields = profile.publicFields;
            const rows = fixture.rows(model);
            diagnostic = {rows:rows.length,fields:model.fields.length,roles:Object.keys(rows[0] || {})};
            verify(rows.length > 0 && model.fields.length > 0, "native_public_fields_populate_rows");
            const fieldRows = rows.filter(row => row.rowType === Fields.FieldsListModel.RowType.Field);
            verify(fieldRows.length === model.fields.length && rows.some(row => row.rowType === Fields.FieldsListModel.RowType.Category),
                "native_model_exposes_categories_and_all_fields");
            const target = rows.findIndex(row => row.field && row.field.key === "open_material_enabled");
            verify(target >= 0, "native_open_material_toggle_present");
            const field = rows[target].field;
            const initial = model.qml_getFieldValue(field.key);
            verify(typeof initial === "boolean" && model.qml_findField(field.categoryKey, field.key).value === initial,
                "native_field_lookup_and_values");
            phase = "edit_history";
            verify(fixture.edit(model, target, "fieldValue", !initial), "native_boolean_edit_accepted");
            verify(model.qml_getFieldValue(field.key) === !initial && model.canUndo && !model.canRedo,
                "native_edit_records_undo");
            verify(profile.publicFields.find(item => item.key === field.key).value === initial,
                "model_edit_keeps_profile_snapshot_unchanged");
            model.qml_requestUndo();
            verify(model.qml_getFieldValue(field.key) === initial && !model.canUndo && model.canRedo,
                "native_undo_restores_value");
            model.qml_requestRedo();
            verify(model.qml_getFieldValue(field.key) === !initial && model.canUndo && !model.canRedo,
                "native_redo_restores_edit");
            profile.qml_setPublicFields(model.fields);
            verify(profile.publicFields.find(item => item.key === field.key).value === !initial
                && stock.publicFields.find(item => item.key === field.key).value === initial,
                "explicit_apply_updates_only_custom_profile");
            const numericRow = rows.findIndex(row => row.field && row.field.key === "irradiance_mWpcm2");
            const numericBefore = model.qml_getFieldValue("irradiance_mWpcm2");
            verify(numericRow >= 0 && fixture.edit(model, numericRow, "fieldJsonValue", JSON.stringify(numericBefore + 1))
                && model.qml_getFieldValue("irradiance_mWpcm2") === numericBefore + 1,
                "native_json_edit_changes_numeric_field");
            model.qml_requestUndo();
            verify(model.qml_getFieldValue("irradiance_mWpcm2") === numericBefore,
                "native_json_edit_can_be_undone");
            phase = "filtering";
            proxy.allowDynamicFiltering = true;
            proxy.allowSorting = true;
            proxy.searchFilter = "__morpfer_no_field_matches_λ__";
            verify(fixture.rows(proxy).length === 0, "native_search_hides_nonmatching_fields_and_categories");
            proxy.searchFilter = "";
            proxy.expandedCategories = rows.filter(row => row.rowType === Fields.FieldsListModel.RowType.Category).map(row => row.categoryName);
            verify(fixture.rows(proxy).some(row => row.rowType === Fields.FieldsListModel.RowType.Field),
                "native_search_reset_and_category_expansion_restore_fields");
            phase = "table";
            const tableRow = rows.findIndex(row => row.field && row.field.key === "early_layer_exposures_and_offsets");
            verify(tableRow >= 0, "native_table_field_present");
            const tableField = fixture.rows(model)[tableRow].field;
            const metadata = tableField.uiData.columnMetadata;
            diagnostic = {metadata,uiData:tableField.uiData};
            verify(metadata.length >= 2 && metadata[0].type === "number", "native_numeric_table_metadata");
            table.modelType = Fields.QmlTableFieldModel.ModelType.Table;
            table.expectedColumnCount = metadata.length;
            table.expectedColumnType = "number";
            table.minimumRowCount = 0;
            table.maximumRowCount = 8;
            table.tableData = tableField.value;
            diagnostic = {rowCount:table.rowCount,columnCount:table.columnCount,
                data:tableField.qml_formatAsSerializedJson(table.tableData)};
            verify(table.rowCount === JSON.parse(diagnostic.data).length && table.columnCount === metadata.length + 2,
                "native_table_has_label_and_action_columns");
            verify(fixture.editCell(table, 0, 1, 9)
                && fixture.cell(table, 0, 1) === 9,
                "native_table_cell_edit");
            verify(tableField.qml_formatAsSerializedJson(table.tableData) !== diagnostic.data
                && tableField.qml_formatAsSerializedJson(tableField.value) === diagnostic.data,
                "table_edits_preserve_source_field_snapshot");
            const count = table.rowCount;
            table.qml_copyRowAt(0);
            verify(table.rowCount === count + 1, "native_table_copies_row");
            table.qml_removeRowAt(1);
            verify(table.rowCount === count, "native_table_removes_row");
            table.qml_insertRow(metadata.map((_,index) => 5 + index));
            verify(table.rowCount === count + 1, "native_table_inserts_row");
            table.qml_sortAscendingOnColumnAt(0);
            verify(fixture.cell(table, 0, 1) <= fixture.cell(table, 1, 1)
                && fixture.cell(table, table.rowCount - 1, 1) === 9,
                "native_table_sorts_numeric_values");
            phase = "array";
            table.modelType = Fields.QmlTableFieldModel.ModelType.Array;
            table.expectedColumnCount = 1;
            verify(fixture.setArray(table, [3,1,2]), "typed_native_array_assigned");
            verify(table.rowCount === 3 && table.columnCount === 3, "native_array_shape");
            table.qml_sortAscendingOnColumnAt(0);
            verify(JSON.stringify(fixture.arrayValues(table)) === "[1,2,3]", "native_array_sort");
            model.fields = [];
            verify(fixture.rows(model).length === 0 && fixture.rows(proxy).length === 0,
                "replacing_fields_clears_model_and_proxy");
            Qt.exit(0);
        } catch (error) { fail(error); }
    }
}
