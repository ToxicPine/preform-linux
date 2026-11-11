import QtQuick
import QtQuick.Window
import UI.Onboarding 1.0 as Tour
import NativeOnboardingFixture 1.0 as Fixtures

Window {
    id: check
    width: 1500
    height: 1000
    visible: true
    readonly property var g_uiRoot: check.contentItem
    readonly property var applicationWindow: check
    readonly property Fixtures.OnboardingFixture fixture: Fixtures.OnboardingFixture {}
    readonly property Tour.OnboardingController controller: Tour.OnboardingController {
        onCurrentStepIndexChanged: check.propertySignals++
        onCurrentStepChanged: check.stepSignals++
        onCompleted: check.completions++
        onAborted: check.aborts++
    }
    readonly property Component tourComponent: Component { Tour.OnboardingController {} }
    property int propertySignals: 0
    property int stepSignals: 0
    property int completions: 0
    property int aborts: 0
    property var retained
    property var view
    property string phase: "metadata"
    property var observations: ({})
    Rectangle {
        id: jobSetupTarget
        objectName: "SidePanel/JobSetupButton"
        x: 1300
        y: 100
        width: 150
        height: 80
        color: "#0066cc"
        visible: check.phase === "target_view"
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"onboarding",phase,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0,observations}));
        Qt.exit(1);
    }
    function contents(item, result) {
        if (typeof item.text === "string") result.push(item.text);
        for (const child of item.children || []) contents(child,result);
    }
    function popup(item) {
        if (typeof item.addArrow === "function") return item;
        for (const child of item.children || []) {
            const found=popup(child);
            if (found) return found;
        }
        return null;
    }
    function hasRightArrow(item) {
        if (typeof item.pointToTheRight === "boolean" && item.visible && item.pointToTheRight) return true;
        return (item.children || []).some(child=>hasRightArrow(child));
    }
    function advanceTargetView() {
        fixture.disposeObject(view);
        phase="target_view";
        for (let i=0;i<9;++i) controller.qml_next();
        const component=Qt.createComponent("qrc:/qt/qml/UI/Onboarding/OnboardingLayer.qml");
        view=component.createObject(check.contentItem,{width:check.width,height:check.height,controller});
        verify(view !== null,"target_layer_created");
        finish.restart();
    }
    Component.onCompleted: Qt.callLater(()=>{
        try {
            const args=Qt.application.arguments;
            const root=args[args.indexOf("--test-root")+1];
            verify(fixture.save(controller,root+"controller.json"),"controller_metadata_saved");
            retained=controller.currentStep;
            verify(fixture.save(retained,root+"step.json"),"step_metadata_saved");
            verify(controller.numberOfSteps === 16 && controller.currentStepIndex === 0,"initial_tour");
            verify(retained.title === "PreForm Tour" && retained.vAlign === Qt.AlignVCenter
                && retained.arrowDirection === Tour.OnboardingStepModel.NoArrow && retained.targetPopupDistance === -1,"first_page");
            verify(Tour.OnboardingStepModel.Left === 1 && Tour.OnboardingStepModel.Right === 2
                && Tour.OnboardingStepModel.Shadow === 1 && Tour.OnboardingStepModel.BoundingBoxShadow === 2,"original_enums");
            verify(fixture.freshSnapshots(controller),"fresh_immutable_snapshots");
            controller.qml_previous();
            verify(stepSignals === 0 && propertySignals === 0,"lower_bound_silent");

            phase="navigation";
            const pages=fixture.pages();
            verify(pages.length === 16,"recovered_page_count");
            for (let index=0; index<pages.length; ++index) {
                if (index) controller.qml_next();
                verify(controller.currentStepIndex === index,"sequential_page_index");
                const page=controller.currentStep;
                for (const field of ["title","text","vAlign","arrowDirection","targetItemName","targetHighlight","targetPopupDistance"])
                    verify(page[field] === pages[index][field],"page_fields_match_upstream");
                for (const field of ["imageUrl","videoUrl"])
                    verify(String(page[field]) === pages[index][field],"page_media_matches_upstream");
                if (index === 9) verify(page.targetPopupDistance === 24 && page.arrowDirection === Tour.OnboardingStepModel.Right,"job_setup_distance");
            }
            controller.qml_next();
            verify(controller.currentStepIndex === 15 && stepSignals === 15 && propertySignals === 15
                && completions === 0 && aborts === 0,"upper_bound_does_not_complete");
            verify(controller.currentStep.title === "A Material for Every Need" && retained.title === "PreForm Tour","immutable_prior_page");
            controller.completed(); controller.aborted();
            verify(completions === 1 && aborts === 1,"view_owned_completion_and_abort");
            for (let i=0;i<15;++i) controller.qml_previous();
            verify(controller.currentStepIndex === 0 && stepSignals === 30 && propertySignals === 30,"reverse_navigation");

            phase="lifetime";
            const temporary=tourComponent.createObject(check);
            const snapshot=temporary.currentStep;
            fixture.disposeObject(temporary);
            gc();
            verify(snapshot.title === "PreForm Tour" && String(snapshot.videoUrl).endsWith("intro.gif"),"snapshot_outlives_controller");

            phase="original_view";
            const component=Qt.createComponent("qrc:/qt/qml/UI/Onboarding/OnboardingLayer.qml");
            verify(component.status === Component.Ready,"original_layer_ready");
            view=component.createObject(check.contentItem,{width:check.width,height:check.height,controller});
            verify(view !== null,"original_layer_created");
            finish.start();
        } catch(error) { fail(error); }
    })
    Timer {
        id: finish
        interval: 500
        onTriggered: {
            try {
                const text=[]; contents(view,text);
                if (phase === "target_view") {
                    verify(text.includes("Job Setup") && text.includes("10 / 16"),"target_page_rendered");
                    const bubble=popup(view);
                    observations={popupX:bubble?.x,popupWidth:bubble?.width,targetX:jobSetupTarget.x,
                        targetVisible:jobSetupTarget.visible,targetName:controller.currentStep.targetItemName};
                    verify(bubble && Math.abs(bubble.x+bubble.width+24-jobSetupTarget.x)<1,"target_popup_distance");
                    verify(hasRightArrow(bubble),"target_arrow_points_right");
                    Qt.exit(0);
                    return;
                }
                verify(text.some(value=>value === "PreForm Tour"),"original_title_rendered");
                verify(text.some(value=>value === "1 / 16"),"original_page_counter");
                const args=Qt.application.arguments;
                const output=args.indexOf("--screenshot");
                if (output < 0) { advanceTargetView(); return; }
                verify(check.contentItem.grabToImage(result=>{
                    try { verify(result.saveToFile(args[output+1]),"screenshot_saved"); advanceTargetView(); }
                    catch(error) { fail(error); }
                }),"screenshot_started");
            } catch(error) { fail(error); }
        }
    }
}
