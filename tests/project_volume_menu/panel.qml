import QtQuick
import QtQuick.Window
import UI 1.1 as UI
import LibPreForm.Native 1.0 as Native
import NativeVolumeMenuFixture 1.0

Window {
    id: root
    width: 640
    height: 480
    visible: true
    property int renamed: -1
    VolumeMenuFixture { id: fixture }
    UI.BuildVolumeMenuController {
        id: controller
        projectInfoProvider: Native.ProjectInfo
        buildVolumeIndex: 0
        onRenameRequested: index => root.renamed = index
    }
    UI.BuildVolumeContextMenu { id: menu; controller: controller }
    Timer {
        interval: 100
        running: true
        onTriggered: {
            try {
                menu.showAtMousePosition(10, 10);
                if (!fixture.click(menu, "Rename") || root.renamed !== 0)
                    throw "original_rename_action";
                menu.showAtMousePosition(10, 10);
                if (!fixture.click(menu, "Duplicate") || Native.ProjectInfo.buildVolumeCount !== 2)
                    throw "original_duplicate_action";
                controller.buildVolumeIndex = 1;
                menu.showAtMousePosition(10, 10);
                if (!fixture.click(menu, "Delete") || Native.ProjectInfo.buildVolumeCount !== 1)
                    throw "original_delete_action";
                Qt.exit(0);
            } catch (error) {
                console.error(JSON.stringify({event:"test_failure",case:"project_volume_menu",
                    code:typeof error === "string" ? error : "qml_exception",
                    line:typeof error === "string" ? 0 : error.lineNumber || 0}));
                Qt.exit(1);
            }
        }
    }
}
