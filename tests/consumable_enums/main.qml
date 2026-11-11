import QtQuick
import QtQuick.Window
import Consumables.Enums 1.0 as Enums

Window {
    id: check
    width: 700
    height: 400
    visible: true
    property QtObject notification
    property int agreements: 0
    property int level: 0
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"consumable_enums",
            code:typeof error === "string" ? error : "qml_exception",level,agreements,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function descendants(item, predicate) {
        let result = predicate(item) ? [item] : [];
        if (item.children) for (const child of item.children) result = result.concat(descendants(child, predicate));
        return result;
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            verify(Enums.MedicalRestrictionLevel.High === 0 && Enums.MedicalRestrictionLevel.Medium === 1
                && Enums.MedicalRestrictionLevel.Low === 2 && Enums.MedicalRestrictionLevel.None === 3,
                "native_values_match_pinned_mac_namespace");
            const component = Qt.createComponent("qrc:/lib/PrintSettings/Editor/qml/EditPage/MedicalRestrictionNotification.qml");
            verify(component.status === Component.Ready, "original_notification_component_ready");
            notification = component.createObject(check.contentItem, {width:check.width});
            verify(notification && notification.medicalRestrictionLevel === Enums.MedicalRestrictionLevel.None
                && !notification.requiresAcknowledgement && notification.item === null,
                "original_unrestricted_default");
            notification.requestAgree.connect(() => ++agreements);
            notification.medicalRestrictionLevel = level;
            settle.start();
        } catch (error) { fail(error); }
    })
    readonly property Timer settle: Timer {
        interval: 60
        onTriggered: {
            try {
                const notice = notification.item;
                verify(notice && notice.title === "Medical Restriction" && notification.requiresAcknowledgement,
                    "original_restricted_notification");
                const buttons = descendants(notice, item => item.text === "I Agree" && typeof item.clicked === "function");
                verify(buttons.length === 1, "original_acknowledgement_button");
                buttons[0].clicked();
                verify(agreements === level + 1 && !notification.isAcknowledged,
                    "original_notification_requests_controller_acknowledgement");
                notification.isAcknowledged = true;
                verify(!notification.requiresAcknowledgement && notification.item
                    && notification.item !== notice, "original_acknowledged_variant");
                ++level;
                if (level < 3) {
                    notification.isAcknowledged = false;
                    notification.medicalRestrictionLevel = level;
                    restart();
                    return;
                }
                notification.medicalRestrictionLevel = Enums.MedicalRestrictionLevel.None;
                verify(!notification.requiresAcknowledgement && notification.item === null,
                    "native_none_clears_original_notification");
                Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    readonly property Timer deadline: Timer { interval:90000; running:true; onTriggered:check.fail("timeout") }
}
