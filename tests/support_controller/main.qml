import QtQuick
import LibPreForm 1.0 as Lib
import LibPreForm.Native 1.0 as Native
import FeatureFlags 1.0 as Flags
import Task 1.0 as Task
import NativeSupportControllerFixture 1.0

Item {
    id: check
    readonly property SupportControllerFixture fixture: SupportControllerFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    readonly property var controller: Native.SupportSettingsController
    readonly property var tracker: Native.SupportSettingsTracker
    readonly property var commands: Native.ProjectCommands
    readonly property var info: Native.ProjectInfo
    property var task
    property string phase: "empty"
    property int states: 0
    property int recalls: 0
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(value,code) { if (!value) throw code; }
    function near(a,b) { return Math.abs(a-b)<0.00001; }
    function point() { return tracker.touchpointSize_mm; }
    function edit(size) { tracker.supportSettings=fixture.edited(tracker.defaultKnobs,size); verify(near(point(),size),"edit_settings"); }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"support_controller",phase:phase,
            code:typeof error === "string"?error:"qml_exception",line:typeof error === "string"?0:error.lineNumber||0,
            canCopy:controller.canCopy,canCopyModelSettings:controller.canCopyModelSettings,canPaste:controller.canPaste,point:point()}));
        Qt.exit(1);
    }
    function test() {
        phase="model";
        const id=info.scene.modelIds[0];
        const model=info.scene.qml_modelIdToModel(id);
        verify(model.supports && model.supports.numContactLocations()>0,"supported_model");
        commands.oneOff_deselectAllModels();
        verify(!controller.canCopy && !controller.canCopyModelSettings,"no_selection");
        const beforeSelect=states;
        commands.oneOff_setSelectedModels([id]);
        verify(controller.canCopy && controller.canCopyModelSettings && states>beforeSelect,"selection_notifies");
        tracker.qml_loadSettingsFromModel(model.supports);
        verify(controller.allTargetsReuseContactLocations,"matching_contacts_reusable");
        edit(0.67);
        verify(!controller.allTargetsReuseContactLocations,"changed_contacts_not_reusable");
        phase="copy_current";
        fixture.setPayload("plain",false);
        verify(!controller.canPaste,"plain_text_not_support_profile");
        verify(controller.qml_copySettings() && controller.canPaste,"copy_current");
        const payload=fixture.payload();
        verify(payload.length>0 && payload===fixture.plainText(),"clipboard_formats_match");
        const fields=JSON.parse(payload).public_fields;
        tracker.qml_reset();
        verify(controller.qml_pasteSettings() && near(point(),0.67),"paste_current");
        verify(controller.qml_copySettings() && JSON.stringify(JSON.parse(fixture.payload()).public_fields)===JSON.stringify(fields),"clipboard_roundtrip");
        phase="copy_model";
        verify(controller.qml_copyModelSettings(),"copy_model");
        edit(0.31);
        verify(controller.qml_pasteSettings() && near(point(),0.58),"paste_model_source");
        phase="recall";
        edit(0.31);
        controller.recallActive=true;
        verify(recalls===1 && near(point(),0.58),"enable_recall");
        edit(0.29);
        controller.recallActive=true;
        verify(recalls===1 && near(point(),0.29),"repeated_recall_noop");
        commands.setModelDisplayNames([id],"Recall identity test");
        verify(near(point(),0.29),"same_support_identity_preserves_edits");
        commands.oneOff_deselectAllModels();
        commands.oneOff_setSelectedModels([id]);
        verify(near(point(),0.58),"reselect_recalls_source");
        controller.recallActive=false;
        edit(0.31);
        commands.oneOff_deselectAllModels();
        commands.oneOff_setSelectedModels([id]);
        verify(recalls===2 && near(point(),0.31),"disabled_recall_preserves_edits");
        phase="core_clipboard";
        commands.copySelectedModels();
        verify(fixture.coreClipboardAvailable(Native.SceneManager),"native_clipboard_has_supports");
        verify(controller.canPaste && controller.qml_pasteSettings() && near(point(),0.58),"paste_native_model_clipboard");
        edit(0.31);
        fixture.setPayload("{",true);
        verify(controller.canPaste,"mime_presence_enables_paste");
        const fallback=fixture.coreClipboardAvailable(Native.SceneManager);
        verify(controller.qml_pasteSettings()===fallback,"malformed_profile_native_fallback");
        verify(near(point(),fallback?0.58:0.31),"fallback_settings");
        phase="hidden";
        commands.hideSelectedModels();
        verify(controller.canCopy && controller.canCopyModelSettings,"hidden_selected_source");
        verify(!controller.allTargetsReuseContactLocations,"no_visible_targets");
        commands.showAllModels();
        phase="multiple";
        commands.copySelectedModels();
        commands.pasteClipboardModels();
        commands.oneOff_selectAllModels();
        verify(info.scene.selectedModelCount>1 && controller.canCopy && !controller.canCopyModelSettings,"multiple_source_guard");
        verify(!controller.qml_copyModelSettings(),"multiple_copy_model_rejected");
        phase="empty_again";
        commands.oneOff_deselectAllModels();
        verify(!controller.canPaste && !controller.qml_copySettings() && !controller.qml_pasteSettings(),"selection_required");
        Qt.exit(0);
    }
    Component.onCompleted: {
        try {
            controller.stateChanged.connect(function(){states++;});
            controller.recallActiveChanged.connect(function(){recalls++;});
            verify(Lib.AppState.supportSettingsController===controller,"app_state_wiring");
            verify(!controller.canCopy && !controller.canCopyModelSettings && !controller.canPaste && !controller.allTargetsReuseContactLocations && !controller.recallActive,"empty_defaults");
            verify(fixture.save(controller,argument("--test-root")+"contract.json"),"contract_write");
            const flag="preform-flag-copyPasteSupportSettings";
            const original=Flags.DynamicManager.qml_enabled(flag);
            verify(controller.featureEnabled===original,"native_feature_flag");
            const count=states;
            Flags.DynamicManager.qml_setOverride(flag,!original);
            verify(controller.featureEnabled===!original && states>count,"feature_update_notifies");
            Flags.DynamicManager.qml_setOverride(flag,original);
            task=loader.createTask(argument("--source-url"));
            task.returning.connect(function(status){
                try { verify(status===Task.I_Task.Succeeded && loader.applyResult(),"load_supported"); test(); }
                catch(error){fail(error);}
            });
            task.start();
        } catch(error){fail(error);}
    }
    readonly property Timer deadline: Timer {interval:180000;running:true;onTriggered:check.fail("deadline");}
}
