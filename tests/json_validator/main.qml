import QtQml
import LibPreForm.Native 1.0 as Native

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.JsonValidator validator: Native.JsonValidator {}
    readonly property Timer deadline: Timer {
        interval: 30000
        running: true
        onTriggered: {
            console.error("Timed out validating shipped presets");
            Qt.exit(1);
        }
    }
    property var templates: []
    property int current: 0
    property var firstTemplate

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function rejects(data, field) {
        const message = validator.validate(data, "ScenePresets");
        verify(message.length > 0, "Invalid preset was accepted: " + field);
        // The native validator reports generic constraint errors for some
        // nested failures; preserve that diagnostic rather than inventing one.
        verify(message.indexOf("JSON file does not match schema:") === 0,
            "Unexpected native diagnostic for " + field + ": " + message);
    }

    function finish() {
        try {
            verify(current === 26, "Incomplete template coverage");
            const copy = () => JSON.parse(JSON.stringify(firstTemplate));
            let data = copy();
            delete data.name;
            rejects(data, "name");
            data = copy();
            data.name = 42;
            rejects(data, "name");
            data = copy();
            data.schema_version = 2;
            rejects(data, "schema_version");
            data = copy();
            data.workspace = "unknown-workspace";
            rejects(data, "workspace");
            data = copy();
            data.GlobalSettings.machine_type = "Unknown printer";
            rejects(data, "machine_type");
            data = copy();
            data.GlobalSettings.layout = "diagonal";
            rejects(data, "layout");
            data = copy();
            data.ModelSettings.units = "feet";
            rejects(data, "units");
            data = copy();
            data.ModelSettings.orientation = [0, 0];
            rejects(data, "orientation");
            // Paths are supported by the schema. Their resolution and validation
            // of the loaded settings happen in the subsequent preset parser.
            data = copy();
            data.GlobalSettings = "settings.json";
            data.ModelSettings = "models.json";
            verify(validator.validate(data, "ScenePresets") === "", "Settings path references were rejected");
            verify(validator.validate(firstTemplate, "MissingSchemaForTests").length > 0,
                "An unavailable schema was accepted");
            // Exercise both native destructors through successful and throwing
            // paths repeatedly, including after a failed schema lookup.
            for (let index = 0; index < 50; ++index) {
                verify(validator.validate(firstTemplate, "ScenePresets") === "", "Valid schema cache was damaged");
                rejects({}, "GlobalSettings");
            }
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }

    function loadNext() {
        if (current === templates.length) {
            finish();
            return;
        }
        const name = templates[current];
        const request = new XMLHttpRequest();
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE)
                return;
            try {
                verify(request.status === 200, "Cannot read shipped template " + name);
                const data = JSON.parse(request.responseText);
                const message = validator.validate(data, "ScenePresets");
                verify(message === "", "Shipped template " + name + " failed validation: " + message);
                if (current === 0)
                    firstTemplate = data;
                current += 1;
                Qt.callLater(loadNext);
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
        };
        request.open("GET", "qrc:/preset_templates/" + name + ".json");
        request.send();
    }

    onTriggered: {
        const indications = ["orthodonticModels", "restorativeModels", "occlusalGuards", "surgicalGuides"];
        const names = [];
        for (const family of ["F4B", "F4BL", "F3B", "F3BL", "F2"]) {
            for (const indication of indications)
                names.push(indication + "_" + family);
            if (family !== "F2")
                names.push("dentureTeeth_" + family);
            if (family === "F4B" || family === "F4BL")
                names.push("dentureBases_" + family);
        }
        templates = names;
        loadNext();
    }
}
