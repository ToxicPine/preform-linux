import QtQml
import Common 1.0 as Common
import NativeBuildOSFixture 1.0

Timer {
    interval: 1
    running: true
    readonly property BuildOSFixture fixture: BuildOSFixture {}
    function verify(ok, code) { if (!ok) throw code; }
    onTriggered: {
        try {
            verify(Common.BuildOS.isLinux() && !Common.BuildOS.isMac() && !Common.BuildOS.isWindows(), "linux_platform_flags");
            verify(Common.BuildOS.buildOSString() === "linux", "native_platform_name");
            verify(Common.BuildOS.buildArchitectureBitsString() === "64", "native_architecture_bits");
            const args = Qt.application.arguments;
            verify(fixture.save(Common.BuildOS, args[args.indexOf("--test-root") + 1] + "contract.json"), "contract_write");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure", case:"build_os",
                code:typeof error === "string" ? error : "qml_exception",
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
