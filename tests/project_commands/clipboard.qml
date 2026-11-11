import QtQuick
import QtQuick.Window
import LibPreForm.Native 1.0 as Native
import NativeProjectCommandsFixture 1.0
import Task 1.0 as Task
Window {
 id: check
 visible:true; width:320; height:240
 readonly property ProjectCommandsFixture fixture:ProjectCommandsFixture {}
 readonly property Native.ModelLoader mesh:Native.ModelLoader {}
 readonly property var commands:Native.ProjectCommands
 readonly property Native.PrintSettingResolver resolver:Native.PrintSettingResolver {}
 readonly property var info:Native.ProjectInfo
 readonly property var history:Native.CommandHistory
 property var task
 property string phase:"load"
 function verify(ok,code){if(!ok)throw code;}
 function command(name,args){phase=name;commands[name].apply(commands,args||[]);}
 function model(){return info.scene.qml_modelIdToModel(info.scene.modelIds[0]);}
 function closeTo(a,b){return Math.abs(a-b)<0.0001;}
 function fail(error){console.error(JSON.stringify({event:"test_failure",case:"project_commands_clipboard",phase:phase,code:typeof error==="string"?error:"qml_exception",line:typeof error==="string"?0:error.lineNumber||0}));Qt.exit(1);}
 function execute(){
  command("oneOff_selectAllModels");
  const scale=model().pose.scaleToMM;
  const rotation=String(model().pose.rotation_world_from_model);
  command("copySelectedModels");
  command("scaleSelectedModels",[2]);
  verify(closeTo(model().pose.scaleToMM,scale*2),"clipboard_scale_setup");
  command("pasteScale");
  verify(closeTo(model().pose.scaleToMM,scale),"clipboard_scale_paste");
  history.undo();verify(closeTo(model().pose.scaleToMM,scale*2),"clipboard_scale_undo");
  command("rotateSelectedModels",[Qt.quaternion(Math.SQRT1_2,0,0,Math.SQRT1_2)]);
  const changed=String(model().pose.rotation_world_from_model);
  verify(changed!==rotation,"clipboard_orientation_setup");
  command("pasteOrientation");
  verify(String(model().pose.rotation_world_from_model)===rotation,"clipboard_orientation_paste");
  history.undo();verify(String(model().pose.rotation_world_from_model)===changed,"clipboard_orientation_undo");
  command("pasteClipboardModels");
  verify(info.scene.modelCount===2,"clipboard_models_paste");
  history.undo();verify(info.scene.modelCount===1,"clipboard_models_undo");
  Qt.exit(0);
 }
 readonly property Timer startup:Timer{interval:200;running:true;onTriggered:{try{
  check.requestActivate();
  const profile=resolver.resolve({machine_type_id:"FORM-4-0",required_capabilities:[],versioned_material_code:"FLGPBK05",layer_thickness_mm:0.1});
  verify(profile,"clipboard_profile");command("changeActivePrintSettingWithAutoPrinterSelection",[profile]);
  const args=Qt.application.arguments;task=mesh.createTask(args[args.indexOf("--source-url")+1]);
  task.returning.connect(function(status){try{verify(status===Task.I_Task.Succeeded,"mesh_load");command("pushToActiveBuildVolume",[mesh.resultScene(),"Clipboard fixture"]);execute();}catch(error){fail(error);}});task.start();
 }catch(error){fail(error);}}}
}
