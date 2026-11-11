import QtQuick
import Core.Rendering 1.0 as Rendering
import NativeSpaceballFixture 1.0

Item {
    id: check
    readonly property Rendering.SpaceballEventManager first: Rendering.SpaceballEventManager {}
    readonly property Rendering.SpaceballEventManager second: Rendering.SpaceballEventManager {}
    readonly property SpaceballFixture fixture: SpaceballFixture {}
    Component.onCompleted: {
        if (first.spaceballSupported !== second.spaceballSupported || !fixture.observe(first)) {
            console.error(JSON.stringify({event: "test_failure", case: "spaceball", code: "native_contract"}));
            Qt.exit(1);
        }
    }
}
