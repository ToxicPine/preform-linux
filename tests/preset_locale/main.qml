import QtQml

QtObject {
    id: root
    property QtObject harness

    Component.onCompleted: {
        try {
            if (Qt.locale().decimalPoint !== ",")
                throw new Error("Run this fixture with a comma-decimal locale");
            const component = Qt.createComponent(Qt.resolvedUrl("../print_setting_resolver/main.qml"));
            if (component.status !== Component.Ready)
                throw new Error(component.errorString());
            harness = component.createObject(root, {expectedDecimalPoint: ","});
            if (!harness)
                throw new Error("Cannot create the preset locale fixture");
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
