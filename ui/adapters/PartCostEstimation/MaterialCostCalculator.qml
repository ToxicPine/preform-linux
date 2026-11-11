import QtQml
import Core.Scene 1.0 as CoreScene

QtObject {
    id: root
    property CoreScene.Scene scene
    property QtObject registry
    readonly property string partCost: values[0]
    readonly property string costOfVisibleSelectedModels: values[1]
    readonly property string costOfExcessMaterial: values[2]
    readonly property string totalPrintCost: values[3]
    signal costCalculationChanged()

    readonly property var values: {
        const revision = internal.revision;
        return registry ? registry.qml_slaCosts(scene) : ["", "", "", ""];
    }
    onValuesChanged: costCalculationChanged()
    readonly property QtObject internal: QtObject {
        property int revision: 0
        readonly property Connections changes: Connections {
            target: root.registry
            function onMaterialCostRegistryChanged() { root.internal.revision++; }
        }
    }
}
