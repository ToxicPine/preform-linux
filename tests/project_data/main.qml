import QtQml
import UI 1.0 as UI

QtObject {
    property UI.BuildVolumeDisplayData volume: volumeContext
    property UI.SceneItemDisplayData item: itemContext
    property UI.MeshEditDisplayData edit: editContext
    property UI.BuildVolumeDisplayData retainedVolume
    property UI.SceneItemDisplayData retainedItem
    property UI.MeshEditDisplayData retainedEdit
    property int volumeChanges: 0
    property int itemChanges: 0
    property int editChanges: 0
    readonly property string volumeText: volume ? [volume.name, volume.numberOfParts,
        volume.numberOfVisibleParts,volume.active,volume.materialName,volume.materialCode,
        volume.printerFamilyName,volume.printerModelName].join("|") : "none"
    readonly property string itemText: item ? [item.name,item.type,item.selected,item.hidden,
        item.active,item.locking,item.modelId,item.subTreeModelIds.join(","),item.numChildren,
        item.outOfBuildVolume,item.hasEdits].join("|") : "none"
    readonly property string editText: edit ? [edit.text,edit.kind,edit.editId,edit.modelId,
        edit.active,edit.hidden,edit.isLast].join("|") : "none"
    readonly property bool valuesValid: volume && item && edit
        && volumeText === "Volume λ|3|2|true|Black|FLGPBK05|Form 4|Form 4B"
        && item.type === UI.SceneItemDisplayData.Cage && item.locking === 3
        && item.name === "Part λ" && item.selected && !item.hidden && item.active
        && String(item.modelId) === "{11111111-2222-3333-4444-555555555555}"
        && item.subTreeModelIds.length === 2 && item.numChildren === 2
        && !item.outOfBuildVolume && item.hasEdits
        && edit.kind === UI.MeshEditDisplayData.Texture && edit.text === "Texture λ"
        && String(edit.editId) === "{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}"
        && edit.modelId === item.modelId && edit.active && !edit.hidden && edit.isLast
    readonly property bool retainedValid: retainedVolume && retainedItem && retainedEdit
        && retainedVolume.name === "Renamed λ" && retainedItem.hidden && retainedEdit.text === "Edited λ"
    readonly property bool destroyed: retainedVolume === null && retainedItem === null && retainedEdit === null
    onVolumeTextChanged: ++volumeChanges
    onItemTextChanged: ++itemChanges
    onEditTextChanged: ++editChanges
    Component.onCompleted: {
        retainedVolume=volume;
        retainedItem=item;
        retainedEdit=edit;
    }
}
