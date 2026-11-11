import QtQml
import LibPreForm 1.0 as PreForm

Timer {
    interval: 1
    running: true
    property var expected: []
    property string expectedLogin: ""
    property var observed
    onTriggered: {
        try {
            const cache = PreForm.PreFormFileOpenEventCache;
            const before = cache.haveFileUrls;
            const actual = Array.from(cache.popFileUrls(), String);
            const normalized = expected.map(function(url) { return String(Qt.resolvedUrl(url)); });
            observed = {before:before, actual:actual, expected:normalized, login:String(cache.getLoginUrl()), arguments:Qt.application.arguments};
            if (before !== (expected.length !== 0) || JSON.stringify(actual) !== JSON.stringify(normalized)
                    || String(cache.getLoginUrl()) !== expectedLogin || cache.haveFileUrls)
                throw "launch_file_queue";
            Qt.exit(0);
        } catch (error) {
            console.error(JSON.stringify({event:"test_failure", case:"file_open_launch",
                code:typeof error === "string" ? error : "qml_exception", observed:observed,
                line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
