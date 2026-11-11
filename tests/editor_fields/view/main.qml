import QtQuick
import QtQuick.Window
import PrintSettings.Fields 1.0 as Fields
import LibPreForm.Native 1.0 as Native
import NativeEditorFieldsFixture 1.0 as Fixtures

Window {
    id: check
    width: 1000
    height: 500
    visible: true
    readonly property Fields.FieldsListModel model: Fields.FieldsListModel {}
    readonly property Fixtures.FieldFixture fixture: Fixtures.FieldFixture {}
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    property var profile
    property var rows
    property var keys: ["open_material_enabled","irradiance_mWpcm2","coarse_early_layers","early_layer_exposures_and_offsets"]
    property int position: -1
    property int row: -1
    property var loader
    property string phase: "initial"
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"editor_fields_view",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,
            key:keys[position],source:loader ? String(loader.source) : null}));
        Qt.exit(1);
    }
    function find(item, name) {
        if (item.objectName === name) return item;
        if (item.children) for (const child of item.children) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }
    function exercise() {
        phase = "exercise_original_control";
        const before = model.qml_getFieldValue(keys[position]);
        if (position === 0) {
            const control = find(loader.item, "_checkBoxFieldSwitch");
            verify(control, "original_checkbox_present");
            control.checked = !before;
            control.clicked();
            verify(model.qml_getFieldValue(keys[position]) === !before && model.canUndo,
                "original_checkbox_changes_native_field_and_history");
        } else if (position === 1) {
            const control = find(loader.item, "_printSettingsSpinBoxField_spinBox");
            verify(control, "original_spinbox_present");
            const value = before + control.stepSize;
            control.value = value;
            control.valueModified();
            verify(model.qml_getFieldValue(keys[position]) === value,
                "original_spinbox_changes_native_numeric_field");
        } else if (position === 2) {
            const control = find(loader.item, "_comboBoxField");
            verify(control && control.model.length > 1, "original_combobox_choices_present");
            const next = (control.currentIndex + 1) % control.model.length;
            const value = control.model[next].value;
            control.currentIndex = next;
            verify(model.qml_getFieldValue(keys[position]) === value,
                "original_combobox_changes_native_enum_field");
        }
        if (position < 3) {
            model.qml_requestUndo();
            verify(model.qml_getFieldValue(keys[position]) === before,
                "original_control_edit_can_be_undone");
        }
    }
    function next() {
        try {
            if (loader) { loader.destroy(); loader = null; }
            if (++position === keys.length) { Qt.exit(0); return; }
            row = rows.findIndex(item => item.field && item.field.key === keys[position]);
            verify(row >= 0, "native_field_present");
            phase = "load_original_field";
            const component = Qt.createComponent("qrc:/qt/qml/PrintSettings/Fields/FieldLoader.qml");
            verify(component.status === Component.Ready, "original_loader_component_ready");
            loader = component.createObject(check.contentItem, {
                field:rows[row].field,
                defaultValue:rows[row].field.qml_getValueFromKnobsAsVariant(profile.baseMaterial),
                modelSearchFilter:"",modelHideDescription:false,modelIndex:row,parentWidth:check.width,
                modelNameColumnWidth:250,modelDescriptionColumnWidth:350,modelValueColumnWidth:250
            });
            verify(loader && loader.status === Loader.Ready && loader.item,
                "original_native_field_control_loaded");
            loader.valueChangeRequested.connect(value => {
                verify(fixture.edit(model,row,"fieldValue",value), "original_control_edit_reaches_native_model");
                loader.field = fixture.rows(model)[row].field;
            });
            phase = "render_original_field";
            advance.start();
        } catch(error) { fail(error); }
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            const stock = resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
            verify(stock && resolver.error === "", "native_profile_resolved");
            profile = stock.qml_copyAndMakeCustom();
            model.fields = profile.publicFields;
            rows = fixture.rows(model);
            next();
        } catch(error) { fail(error); }
    });
    Timer {
        id: advance
        interval: 100
        onTriggered: {
            try { check.exercise(); check.next(); }
            catch(error) { check.fail(error); }
        }
    }
}
