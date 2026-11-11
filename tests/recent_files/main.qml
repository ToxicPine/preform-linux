import QtQml
import NativeRecentFilesFixture 1.0

Timer {
    interval: 1
    running: true
    readonly property RecentFilesFixture fixture: RecentFilesFixture {}
    readonly property var registry: fixture.registry()
    property int changes: 0
    function argument(name) { const args = Qt.application.arguments; return args[args.indexOf(name) + 1]; }
    function verify(condition, code) { if (!condition) throw code; }
    function values() { return Array.from(registry.allFilesList, String); }
    function same(actual, expected, code) { verify(JSON.stringify(actual) === JSON.stringify(expected), code); }
    onTriggered: {
        const phase = argument("--phase");
        try {
            verify(registry && fixture.discardedResult(registry), "typed_registry_contract");
            registry.allFilesListChanged.connect(function() { changes++; });
            if (phase === "write") {
                same(values(), [], "initial_empty_list");
                registry.clearPaths();
                registry.addNewRecentFiles([]);
                verify(changes === 2, "empty_mutations_notify");
                registry.addNewRecentFiles(["file:///tmp/first.form", "file:///tmp/second.form", ""]);
                same(values(), ["file:///tmp/second.form", "file:///tmp/first.form"], "batch_last_is_most_recent");
                registry.addNewRecentFiles(["file:///tmp/first.form"]);
                same(values(), ["file:///tmp/first.form", "file:///tmp/second.form"], "duplicate_moves_to_front");
                registry.addNewRecentFiles(["relative/form.form?discard#fragment", "https://example.test/part.form?q=1", "file:///tmp/模型%20folder.form"]);
                verify(registry.makeUserVisiblePathFromUrl(registry.allFilesList[0]) === "/tmp/模型 folder.form"
                    && registry.makeUserVisiblePathFromUrl(registry.allFilesList[1]) === "", "local_display_and_remote_preservation");
                verify(String(registry.allFilesList[2]) === argument("--test-root") + "relative/form.form", "relative_url_made_absolute");
                const many = [];
                for (let i = 0; i < 20; i++) many.push("file:///tmp/recent-" + i + ".form");
                registry.addNewRecentFiles(many);
                verify(registry.allFilesList.length === 14
                    && String(registry.allFilesList[0]) === "file:///tmp/recent-19.form"
                    && String(registry.allFilesList[13]) === "file:///tmp/recent-6.form", "fourteen_entry_limit");
                registry.addNewRecentFiles(["file:///tmp/recent-6.form", "file:///tmp/final%20模型.form", "relative/form.form?discard#fragment"]);
                verify(registry.allFilesList.length === 14 && changes === 7, "one_notification_per_batch");
            } else if (phase === "restore") {
                verify(registry.allFilesList.length === 14 && changes === 0
                    && String(registry.allFilesList[0]) === argument("--test-root") + "relative/form.form"
                    && registry.makeUserVisiblePathFromUrl(registry.allFilesList[1]) === "/tmp/final 模型.form"
                    && String(registry.allFilesList[2]) === "file:///tmp/recent-6.form", "persistence_across_processes");
            } else if (phase === "clear") {
                registry.clearPaths();
                registry.clearPaths();
                verify(registry.allFilesList.length === 0 && changes === 2, "clear_persists_and_always_notifies");
            } else if (phase === "seed") {
                verify(registry.allFilesList.length === 14 && changes === 0, "startup_truncation");
                same(values().slice(0, 4), ["file:///tmp/seed.form", "file:///tmp/seed.form", "relative/saved.form", "https://example.test/missing.form"], "startup_preserves_duplicates_relative_and_missing");
            } else if (phase === "deduplicate") {
                registry.addNewRecentFiles(["file:///tmp/seed.form"]);
                verify(registry.allFilesList.length === 13 && changes === 1
                    && values().filter(value => value === "file:///tmp/seed.form").length === 1,
                    "add_removes_all_restored_duplicates");
            } else throw "unknown_phase";
            verify(fixture.save(registry, argument("--test-root")), "native_list_and_contract_snapshot");
            Qt.exit(0);
        } catch(error) {
            console.error(JSON.stringify({event:"test_failure",case:"recent_files",phase:phase,
                code:typeof error === "string" ? error : "qml_exception", line:typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
