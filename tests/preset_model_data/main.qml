import QtQml

QtObject {
    property var retained
    property bool valid: false
    readonly property bool survived: retained !== undefined &&
                                    retained.displayName === "queued-model-λ.stl" &&
                                    retained.isLoaded === false
    Component.onCompleted: {
        retained = models[0];
        valid = models.length === 1 && survived &&
                retained.path.toString() === "file:///tmp/queued-model-λ.stl";
    }
}
