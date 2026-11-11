import QtQml
import Core.UI 1.0 as CoreUI
import UI 1.1 as UI
import NativeUnitLabelsFixture 1.0

Timer {
    id: check
    interval: 1
    running: true
    readonly property UnitLabelsFixture fixture: UnitLabelsFixture {}
    function verify(ok, code) { if (!ok) throw code; }
    onTriggered: {
        try {
            const labels = fixture.labels();
            verify(labels, "singleton");
            const expected = {mm:"mm", um:"µm", micrometers:"µm", in_:"in", mL:"mL", L:"L", g:"g", kg:"kg", deg:"°"};
            for (const name of Object.keys(expected))
                verify(labels[name] === expected[name], "original_label_" + name);
            fixture.setLocale("en_US");
            for (const [number, formatted, volumeUnit, massUnit] of [
                [0,"0.00","mL","g"],
                [0.0049,"<\u00a00.01","mL","g"],
                [0.005,"0.01","mL","g"],
                [1000,"1,000.00","mL","g"],
                [1000.01,"1.00","L","kg"],
                [-1,"-1.00","mL","g"]
            ]) {
                verify(UI.MaterialUiHelpers.qml_formatVolume_mL(number)===formatted+"\u00a0"+volumeUnit,"volume_boundary_format");
                verify(UI.MaterialUiHelpers.qml_formatMass_g(number)===formatted+"\u00a0"+massUnit,"mass_boundary_format");
            }
            verify(UI.MaterialUiHelpers.qml_formatLayerThickness_mm(0.1)==="0.100\u00a0mm","thickness_precision");
            fixture.setLocale("de_DE");
            verify(UI.MaterialUiHelpers.qml_formatVolume_mL(123.5)==="123,50\u00a0mL","volume_locale");
            verify(UI.MaterialUiHelpers.qml_formatMass_g(1234567)==="1.234,57\u00a0kg","mass_locale");
            fixture.setLocale("C");
            verify(CoreUI.PreFormURLs.sizeScale === "https://support.formlabs.com/s/article/Scaling-a-model-in-PreForm", "size_help_url");
            verify(fixture.installTranslator(), "translator_install");
            verify(UI.MaterialUiHelpers.qml_formatVolume_mL(0.0049)==="<\u00a00.01\u00a0translated:mL","translated_volume_unit");
            verify(UI.MaterialUiHelpers.qml_formatMass_g(2000)==="2.00\u00a0translated:kg","translated_mass_unit");
            // Constant QML bindings may cache values. Direct property reads must
            // still call Qt translation, as the original native getters do.
            for (const name of Object.keys(expected))
                verify(fixture.read(labels,name) === "translated:" + expected[name], "translation_context_" + name);
            const args = Qt.application.arguments;
            const root = args[args.indexOf("--test-root") + 1];
            verify(fixture.save(labels,root + "contract.json"), "contract_write");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"unit_labels",
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
