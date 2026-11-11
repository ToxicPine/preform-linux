import QtQml
import QtQuick
import QtQuick.Window
import PreFormLinux 1.0 as Native

Window {
    id: testWindow
    width: 320
    height: 240
    minimumWidth: 160
    minimumHeight: 120
    readonly property string phase: Qt.application.arguments[Qt.application.arguments.indexOf("--test-phase") + 1]
    readonly property Native.MainWindowRegistry registry: Native.MainWindowRegistry { window: testWindow }

    Component.onCompleted: {
        show();
        if (phase === "seed") {
            width = 640;
            height = 480;
        }
        verify.start();
    }
    Timer {
        id: verify
        interval: 200
        onTriggered: {
            if (testWindow.registry.window !== testWindow) {
                console.error(JSON.stringify({event: "test_failure", case: "window_registry", code: "window_assignment"}));
                Qt.exit(1);
                return;
            }
            if (testWindow.phase === "seed" || testWindow.phase === "restore") {
                if (testWindow.width !== 640 || testWindow.height !== 480) {
                    console.error(JSON.stringify({event: "test_failure", case: "window_registry", code: "restored_dimensions", actual: [testWindow.width, testWindow.height], expected: [640, 480]}));
                    Qt.exit(1);
                    return;
                }
            } else if (testWindow.phase === "clamp") {
                if (testWindow.width > testWindow.Screen.width || testWindow.height > testWindow.Screen.height
                        || Math.abs(testWindow.x) >= 100000 || Math.abs(testWindow.y) >= 100000) {
                    console.error(JSON.stringify({event: "test_failure", case: "window_registry", code: "geometry_not_clamped", geometry: [testWindow.x, testWindow.y, testWindow.width, testWindow.height]}));
                    Qt.exit(1);
                    return;
                }
            } else {
                console.error(JSON.stringify({event: "test_failure", case: "window_registry", code: "unknown_phase", phase: testWindow.phase}));
                Qt.exit(1);
                return;
            }
            testWindow.registry.window = null;
            Qt.exit(0);
        }
    }
    Timer {
        running: true
        interval: 10000
        onTriggered: {
            console.error(JSON.stringify({event: "test_failure", case: "window_registry", code: "timeout", phase: testWindow.phase}));
            Qt.exit(1);
        }
    }
}
