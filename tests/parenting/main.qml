import QtQuick
import QtQuick.Window
import UI 1.1 as UI

Window {
    id: check
    property var cleanup: []
    property var firstOwner
    property var secondOwner
    property var child
    property int phase: 0
    readonly property Component factory: Component {
        Item {
            property int token: 0
            Component.onDestruction: check.cleanup.push(token)
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "parenting",
            code: typeof error === "string" ? error : "qml_exception", phase: phase, cleanup: cleanup}));
        Qt.exit(1);
    }
    Timer {
        interval: 25
        running: true
        repeat: true
        onTriggered: {
            try {
                switch (check.phase) {
                case 0:
                    check.firstOwner = check.factory.createObject(check.contentItem, {token: 1});
                    check.secondOwner = check.factory.createObject(check.contentItem, {token: 2});
                    check.child = check.factory.createObject(check.firstOwner, {token: 3});
                    verify(check.child.parent === check.firstOwner, "initial_visual_parent");
                    UI.SetQObjectParent.setQObjectParent(check.child, check.secondOwner);
                    UI.SetQObjectParent.setQObjectParent(check.child, check.secondOwner);
                    verify(check.child.parent === check.firstOwner, "visual_parent_unchanged");
                    check.firstOwner.destroy();
                    break;
                case 1:
                    verify(check.cleanup.join(",") === "1", "old_owner_released");
                    verify(check.child !== null && check.child.token === 3 && check.child.parent === null,
                        "reparented_child_survives");
                    check.secondOwner.destroy();
                    break;
                case 2:
                    verify(JSON.stringify(check.cleanup.slice().sort()) === "[1,2,3]",
                        "new_owner_destroys_child");
                    check.firstOwner = check.factory.createObject(check.contentItem, {token: 4});
                    check.child = check.factory.createObject(check.firstOwner, {token: 5});
                    UI.SetQObjectParent.setQObjectParent(check.child, null);
                    verify(check.child.parent === check.firstOwner, "detach_keeps_visual_parent");
                    check.firstOwner.destroy();
                    break;
                case 3:
                    verify(check.child !== null && check.child.token === 5 && check.child.parent === null,
                        "detached_child_survives");
                    verify(check.cleanup.indexOf(5) === -1, "detached_child_not_deleted");
                    check.child.destroy();
                    break;
                case 4:
                    verify(JSON.stringify(check.cleanup.slice().sort()) === "[1,2,3,4,5]",
                        "detached_child_cleanup");
                    Qt.exit(0);
                    return;
                }
                check.phase++;
            } catch (error) { check.fail(error); }
        }
    }
}
