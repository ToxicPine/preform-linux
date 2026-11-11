import QtQuick
import QtQuick.Window
import UI 1.0 as UI
import PrintSettings 1.0 as Settings
import PrintSettings.Editor 1.0 as Editor

Window {
    id: check
    width: 288
    height: 96
    visible: true
    color: "white"
    property int phase: 0
    property int materialChanges: 0
    property int colorChanges: 0
    property int pending: 0
    property string templateText
    property bool probeDestroyed: false
    readonly property Component lifetimeProbe: Component {
        UI.ResinDroplet { Component.onDestruction: check.probeDestroyed = true }
    }
    readonly property Editor.PrintSettingsListModel profiles: Editor.PrintSettingsListModel { registry: Settings.Registry }
    UI.ResinDroplet {
        id: droplet
        width: 128
        height: 64
        onMaterialCodeChanged: ++check.materialChanges
        onColorChanged: ++check.colorChanges
    }
    Item {
        id: reference
        x: 144
        width: 128
        height: 64
        Image {
            id: image
            width: 64
            height: 64
            anchors.horizontalCenter: parent.horizontalCenter
            sourceSize: Qt.size(64, 64)
            source: "qrc:/lib/UI/icons/resin_droplets/Unknown.svg"
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function argument(key) { return Qt.application.arguments[Qt.application.arguments.indexOf(key) + 1]; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "resin_droplet",
            code: typeof error === "string" ? error : "qml_exception", phase,
            materialChanges, colorChanges, pending, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function capture(item, suffix) {
        ++pending;
        verify(item.grabToImage(result => {
            try {
                verify(result.saveToFile(argument("--capture-directory") + "/" + phase + "-" + suffix + ".png"),
                    "capture_saved");
                if (--pending === 0) next();
            } catch (error) { fail(error); }
        }, Qt.size(128, 64)), "capture_requested");
    }
    function next() {
        ++phase;
        if (phase === 1) {
            droplet.materialCode = "FLGPGR04";
            image.source = "qrc:/lib/UI/icons/resin_droplets/FLGPGR.svg";
        } else if (phase === 2) {
            const changes = materialChanges;
            droplet.materialCode = "FLGPGR04";
            verify(materialChanges === changes, "equivalent_material_is_silent");
            droplet.materialCode = "NOT-A-MATERIAL-λ";
            image.source = "qrc:/lib/UI/icons/resin_droplets/Unknown.svg";
        } else if (phase === 3 || phase === 4) {
            const color = phase === 3 ? "#32d583" : "#f12768";
            droplet.color = color;
            image.source = "data:image/svg+xml," + encodeURIComponent(templateText.replace("%1", color));
        } else if (phase === 5) {
            const changes = colorChanges;
            droplet.color = "#f12768";
            verify(colorChanges === changes, "equivalent_color_is_silent");
            droplet.materialCode = "FLGPGR01";
            droplet.color = "none";
            image.source = "qrc:/lib/UI/icons/resin_droplets/FLGPGR.svg";
        } else {
            verify(materialChanges === 3 && colorChanges === 3, "original_property_notification_counts");
            const probe = lifetimeProbe.createObject(check.contentItem);
            verify(probe, "painted_item_created_dynamically");
            probe.destroy();
            released.start();
            return;
        }
        settle.start();
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            verify(droplet.materialCode === "" && droplet.color === "none", "original_constructor_defaults");
            const xhr = new XMLHttpRequest();
            xhr.open("GET", "qrc:/metadata/resin-droplet.svg", false);
            xhr.send();
            templateText = xhr.responseText;
            verify(templateText.includes("%1"), "pinned_svg_template_available");
            verify(profiles.printSettings.length > 0, "native_material_profiles_available");
            for (const profile of profiles.printSettings.slice(0, 12)) {
                verify(droplet.qml_getMaterialIconColor(profile.qml_reduceToKnobs().material_Scene) === profile.materialIconColor,
                    "native_knob_icon_color_matches_profile");
            }
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 150
        onTriggered: {
            try {
                verify(image.status === Image.Ready, "reference_svg_ready");
                capture(droplet, "actual");
                capture(reference, "reference");
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
    readonly property Timer released: Timer {
        interval: 50
        onTriggered: {
            try {
                verify(check.probeDestroyed, "painted_item_qml_destruction_handler");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
}
