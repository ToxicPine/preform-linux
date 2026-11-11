import QtQml
import FileFormats 1.0

Timer {
    id: check
    interval: 1
    running: true

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function equal(actual, expected, message) {
        verify(JSON.stringify(actual) === JSON.stringify(expected), message);
    }

    onTriggered: {
        try {
            const f = KnownFormats;
            const names = ["STL", "OBJ", "3MF", "STEP", "SOLIDWORKS", "PTC Creo",
                "JT", "CATIA V5", "Inventor", "Rhino"];
            const extensions = ["form", "fps", "stl", "obj", "3mf", "step", "stp",
                "stpz", "SLDPRT", "SLDASM", "prt", "asm", "jt", "CATPart",
                "CATProduct", "ipt", "iam", "3dm"];
            const modelFilters = ["STL Files (*.stl)", "Wavefront OBJ Files (*.obj)",
                "3MF Files (*.3mf)", "STEP Files (*.step *.stp *.stpz)",
                "SOLIDWORKS Files (*.SLDPRT *.SLDASM)", "PTC Creo Files (*.prt *.asm)",
                "Jupiter Tessellation (JT) Files (*.jt)", "CATIA V5 Files (*.CATPart *.CATProduct)",
                "Autodesk Inventor Files (*.ipt *.iam)", "Rhino 3D Files (*.3dm)"];
            equal(f.qml_getModelFileShortNames(), names, "Default model names differ");
            equal(f.qml_getModelFileShortNames(true), names, "Beta-inclusive model names differ");
            equal(f.qml_getModelFileShortNames(false), names, "Stable model names differ");
            for (const includeBeta of [true, false]) {
                equal(f.qml_getSceneImportFormatsShortNames(includeBeta), ["FORM", "FPS"].concat(names),
                    "Scene names differ");
            }
            equal(f.qml_getSceneImportFormatsShortNames(), ["FORM", "FPS"].concat(names),
                "Default scene names differ");
            equal(f.qml_getSceneImportFormatsExtensions(), extensions, "Scene extensions differ");
            equal(f.qml_getModelFileFilters(), ["All Model Files (*.form *.stl *.obj *.3mf *.step *.stp *.stpz *.SLDPRT *.SLDASM *.prt *.asm *.jt *.CATPart *.CATProduct *.ipt *.iam *.3dm)",
                "FORM Files (*.form)"].concat(modelFilters), "Model filters differ");
            equal(f.qml_getSceneImportFileFilters(), ["All Supported Files (*.form *.fps *.stl *.obj *.3mf *.step *.stp *.stpz *.SLDPRT *.SLDASM *.prt *.asm *.jt *.CATPart *.CATProduct *.ipt *.iam *.3dm)",
                "PreForm Jobs (*.form)", "Formlabs Print Settings (*.fps)"].concat(modelFilters),
                "Scene filters differ");
            equal(f.qml_getMaterialImportFileFilters(), ["Formlabs Print Settings (*.fps)"],
                "Material import filter differs");
            equal(f.qml_getMaterialExportFileFilters(), ["Formlabs Print Settings (*.fps)"],
                "Material export filter differs");
            for (const [metadata, name, filter] of [
                [f.FORM, "FORM", "PreForm Jobs (*.form)"],
                [f.MODEL_STL, "STL", "STL Files (*.stl)"],
                [f.MATERIAL_FPS, "FPS", "Formlabs Print Settings (*.fps)"]
            ]) {
                verify(metadata.qml_userVisibleNameShort() === name, "Metadata name differs");
                verify(metadata.qml_fileFilter() === filter, "Metadata filter differs");
            }
            for (const extension of extensions) {
                const url = "file:///tmp/部品%20test." + extension;
                const cad = extensions.indexOf(extension) >= extensions.indexOf("step");
                verify(f.qml_isSupportedModelFile(url) === (extension !== "form" && extension !== "fps"),
                    "Wrong model classification for " + extension);
                verify(f.qml_isSupportedCadFile(url) === cad, "Wrong CAD classification for " + extension);
                verify(f.qml_isSupportedMaterialFile(url) === (extension === "fps"), "Wrong material classification");
                verify(f.FORM.qml_isSameFormat(url) === (extension === "form"), "Wrong FORM match");
                verify(f.MODEL_STL.qml_isSameFormat(url) === (extension === "stl"), "Wrong STL match");
                verify(f.MATERIAL_FPS.qml_isSameFormat(url) === (extension === "fps"), "Wrong FPS match");
            }
            // Matching is a URL/suffix check; existence and successful decoding
            // belong to import. Preserve case folding and URL component handling.
            for (const url of ["file:///tmp/part.STL", "file:///tmp/part.StL", "part.stl",
                "file:///tmp/.stl", "file:///tmp/part.stl?download=1",
                "file:///tmp/part.stl#mesh", "https://example.test/part.stl"]) {
                verify(f.qml_isSupportedModelFile(url) && f.MODEL_STL.qml_isSameFormat(url),
                    "Supported STL URL rejected: " + url);
            }
            for (const url of ["", "file:///tmp/part.stl.backup", "file:///tmp/part.stl/",
                "file:///tmp/part.json", "file:///tmp/part"]) {
                verify(!f.qml_isSupportedModelFile(url) && !f.qml_isSupportedCadFile(url)
                    && !f.qml_isSupportedMaterialFile(url), "Unsupported URL accepted: " + url);
            }
            // Exercise independently owned descriptors and their native virtual
            // destructors, rather than only process-lifetime singleton objects.
            for (let index = 0; index < 20; ++index) {
                const instance = Qt.createQmlObject("import FileFormats.Native 1.0; KnownFormats {}", check);
                verify(instance.MODEL_STL.qml_fileFilter() === "STL Files (*.stl)", "Descriptor copy failed");
                instance.destroy();
            }
            Qt.callLater(() => Qt.exit(0));
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
