import QtQml
import NativeFileDialogFixture 1.0 as Fixtures

Timer {
    id: check
    running: true
    interval: 1
    property int changes: 0
    readonly property Fixtures.FileDialogFixture fixture: Fixtures.FileDialogFixture {}
    function verify(condition, code) { if (!condition) throw code; }
    onTriggered: {
        const args=Qt.application.arguments;
        const phase=args[args.indexOf("--file-dialog-phase")+1];
        try {
            const registry=fixture.registry();
            verify(registry,"registered_singleton_available");
            registry.fileDialogDefaultFolderChanged.connect(()=>++changes);
            if (phase === "write") {
                verify(registry.fileDialogDefaultFolder === "","empty_default");
                const root=args[args.indexOf("--test-root")+1];
                verify(fixture.save(registry,root+"contract.json"),"contract_saved");
                registry.setDialogDefaultFolder("file:///tmp/模型%20folder");
                verify(registry.fileDialogDefaultFolder === "/tmp/模型 folder" && changes === 1,"local_url_decoded");
                registry.setDialogDefaultFolder("file:///tmp/模型 folder");
                verify(changes === 1,"equivalent_url_is_silent");
                registry.fileDialogDefaultFolder="file:///tmp/another%20folder";
                verify(registry.fileDialogDefaultFolder === "/tmp/another folder" && changes === 2,"string_setter_uses_url_semantics");
                registry.setDialogDefaultFolder("https://example.test/models?q=1#part");
                verify(registry.fileDialogDefaultFolder === "https://example.test/models?q=1#part" && changes === 3,"remote_url_preserved");
            } else if (phase === "restore") {
                verify(registry.fileDialogDefaultFolder === "https://example.test/models?q=1#part" && changes === 0,"stored_folder_restored");
                registry.setDialogDefaultFolder("file:///tmp/模型%20folder");
            } else if (phase === "legacy") {
                verify(registry.fileDialogDefaultFolder === "/tmp/legacy folder" && changes === 0,"legacy_file_url_migrated_on_read");
            } else if (phase === "malformed") {
                verify(registry.fileDialogDefaultFolder === "/tmp","qt_base64_decoding_policy");
            } else throw "unknown_phase";
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"file_dialog_registry",phase,
                code:typeof error === "string" ? error : "qml_exception"}));
            Qt.exit(1);
        }
    }
}
