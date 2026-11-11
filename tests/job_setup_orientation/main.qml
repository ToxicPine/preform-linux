import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import UI.JobSetup 1.0 as Job
import UI.ColumnGrid 1.0 as Columns
import NativeOrientationFixture 1.0 as Fixtures

Window {
    id: check
    width: 1200
    height: 750
    visible: true
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Fixtures.OrientationFixture fixture: Fixtures.OrientationFixture {}
    readonly property Component factoryComponent: Component { Native.JobSetupStepFactory {} }
    property Job.OrientationStep step
    property Job.BaseJobSetupStep baseStep: step
    property var model
    property var retained
    property var section
    property var baseline
    property var retiringFactory
    property var retiringStep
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
    function verify(condition, code) { if (!condition) throw code; }
    function expect(names, code) { verify(JSON.stringify(events) === JSON.stringify(names),code); events=[]; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"job_setup_orientation",phase,
            code:typeof error === "string" ? error : "qml_exception",events,factoryCode:factory.error,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function titles(value) { return value.cardList.map(card=>card.title).join(","); }
    function settings(enabled, pitch) {
        const value=factory.orientationSettings(step);
        verify(factory.error === "" && value.enabled === enabled && value.rotation.length === 3
            && value.rotation[0] === 0 && Math.abs(value.rotation[1]-pitch)<0.00001 && value.rotation[2] === 0,
            "orientation_settings_match_enabled_state_and_y_rotation");
    }
    function configure(choice, angle) { verify(factory.configureOrientationStep(step,choice,angle) && factory.error === "","orientation_configured"); }
    function descendants(item,predicate) {
        let found=predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) found=found.concat(descendants(child,predicate));
        return found;
    }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            baseline=JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs());
            step=factory.orientationStep(0,5);
            verify(step && baseStep && factory.error === "","typed_orientation_step");
            verify(baseStep.visible && baseStep.canBeHalfWidth && baseStep.stepNumber === 5 && baseStep.section === 2
                && baseStep.shortTitle === "Orientation" && baseStep.title === "Choose Orientation"
                && baseStep.description === "Automatically orients your parts according to your preferences."
                && baseStep.learnMoreLinkUrl === "" && baseStep.linkText === "" && baseStep.linkTooltipText === ""
                && baseStep.notifications.length === 0 && baseStep.actionButtonComponentUrl.toString() === "",
                "original_orientation_step_defaults");
            model=step.orientationSelectionModel;
            retained=step.orientationSelectionModel;
            verify(model !== retained && titles(model) === "Flat,Vertical,Tilted By:,None" && model.qml_isCardSelected(model.cardList[3])
                && step.tiltAngle === 0,"fresh_category_filtered_models_default_to_none");
            const args=Qt.application.arguments,root=args[args.indexOf("--test-root")+1];
            for (const entry of [[step,"step"],[model,"selection"],[model.cardList[0],"card"]])
                verify(fixture.save(entry[0],root+entry[1]+".json"),"original_qt_contract_saved");
            verify(model.cardList[0].description === "Flat surfaces will face directly toward the build platform."
                && model.cardList[1].description.startsWith("Print models vertically.")
                && model.cardList[2].description === "Tilt models to control support placement."
                && model.cardList[3].description === "Don't change model orientation as part of print setup.","original_card_text");
            verify(step.qml_isTiltOption(model.cardList[2]) && step.qml_isTiltOption(retained.cardList[2])
                && !step.qml_isTiltOption(model.cardList[0]) && !step.qml_isTiltOption(null),"tilt_predicate_uses_card_choice");
            const splints=factory.orientationStep(1,0).orientationSelectionModel;
            const all=factory.orientationStep(2,0).orientationSelectionModel;
            verify(titles(splints) === titles(model) && splints.cardList[1].description.startsWith("Print splints vertically.")
                && titles(all) === "Flat,Vertical,Vertical,Tilted By:,None","category_specific_vertical_options");
            section=factory.section("Model Settings",[step]);
            verify(section.summaryText === "None","default_summary_is_none");
            for (const signal of ["selectionChanged","selectedOrientationChanged","orientationSelectionModelChanged","tiltAngleChanged","cardClicked"])
                step[signal].connect(()=>events.push(signal));
            settings(false,0);
            model.qml_selectCard(model.cardList[0]);
            expect(["selectionChanged","orientationSelectionModelChanged","cardClicked"],"selection_signal_order");
            verify(section.summaryText === "Flat" && retained.qml_isCardSelected(retained.cardList[3]),"summary_updates_and_old_model_is_independent");
            settings(true,0);
            model.qml_selectCard(model.cardList[0]);
            expect(["cardClicked"],"repeated_click_is_not_a_selection_change");
            model.qml_selectCard(model.cardList[1]);
            expect(["selectionChanged","orientationSelectionModelChanged","cardClicked"],"vertical_selection");
            settings(true,-90);
            configure(3,null);
            expect(["selectionChanged","orientationSelectionModelChanged"],"external_splint_selection");
            settings(true,90);
            verify(!step.orientationSelectionModel.cardList.some(card=>step.orientationSelectionModel.qml_isCardSelected(card)),
                "hidden_selection_is_preserved");
            configure(4,null);
            expect(["selectionChanged","orientationSelectionModelChanged"],"tilt_without_prior_edit_is_selectable");
            settings(true,0);
            step.tiltAngle=37.5;
            expect(["tiltAngleChanged"],"tilt_edit_does_not_rebuild_or_select");
            settings(true,37.5);
            step.tiltAngle=37.5;
            expect([],"unchanged_radian_value_is_silent");
            configure(1,-135);
            expect(["selectionChanged","orientationSelectionModelChanged","tiltAngleChanged"],"selection_precedes_supplied_angle");
            settings(true,0);
            verify(Math.abs(step.tiltAngle+135)<0.000001,"stored_angle_survives_non_tilt_selection");
            verify(!factory.configureOrientationStep(step,8,null) && factory.error === "ExpectedOrientationChoice"
                && !factory.configureOrientationStep(step,4,"invalid") && factory.error === "ExpectedOrientationAngle",
                "invalid_configuration_does_not_mutate_state");
            expect([],"rejected_configuration_is_silent");
            configure(4,45);
            expect(["selectionChanged","orientationSelectionModelChanged","tiltAngleChanged"],"restore_tilt_for_original_view");
            phase="original_view";
            view.active=true;
            rendered.start();
        } catch(error) { fail(error); }
    });
    Timer {
        id:rendered
        interval:500
        onTriggered: {
            try {
                verify(view.status === Loader.Ready && view.item && view.item.implicitHeight>0,"original_orientation_view_renders");
                const spin=descendants(view.item,item=>item.objectName === "_orientationTiltAngleSpinBox");
                verify(spin.length === 4,"original_orientation_controls_created");
                const tilt=spin.find(item=>item.parent.visible);
                verify(tilt && Math.abs(tilt.value-45)<0.00001,"visible_tilt_control_uses_degree_value");
                tilt.value=-60;
                expect(["tiltAngleChanged"],"original_spinbox_updates_radian_state");
                settings(true,-60);
                const card=descendants(view.item,item=>item.contentItem !== undefined && typeof item.clicked === "function"
                    && item.children && descendants(item,c=>c.text === "Flat").length>0);
                verify(card.length === 1,"original_flat_card_found");
                card[0].clicked();
                expect(["selectionChanged","orientationSelectionModelChanged","cardClicked"],"original_card_updates_step");
                replaced.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id:replaced
        interval:600
        onTriggered: {
            try {
                verify(section.summaryText === "Flat" && view.item.implicitHeight>0,"animated_view_replacement_preserves_summary");
                view.active=false;
                retiringFactory=factoryComponent.createObject(check);
                retiringStep=retiringFactory.orientationStep(0,0);
                retained=retiringStep.orientationSelectionModel;
                retiringFactory.destroy();
                phase="step_lifetime";
                released.start();
            } catch(error) { check.fail(error); }
        }
    }
    Timer {
        id:released
        interval:100
        onTriggered: {
            try {
                retained.qml_selectCard(retained.cardList[2]);
                verify(retained.qml_isCardSelected(retained.cardList[2]),"exposed_selection_model_survives_step");
                expect([],"expired_step_is_disconnected");
                verify(JSON.stringify(Native.ProjectInfo.activePrintSetting.qml_reduceToKnobs().getKeyValuePairs()) === baseline,
                    "orientation_controls_do_not_mutate_active_project");
                Qt.exit(0);
            } catch(error) { check.fail(error); }
        }
    }
}
