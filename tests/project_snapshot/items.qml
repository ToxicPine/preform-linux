import QtQml
import LibPreForm.Native 1.0 as Native
import NativeProjectSnapshotFixture 1.0
import Task 1.0 as Task

QtObject {
    id: check
    readonly property ProjectSnapshotFixture fixture: ProjectSnapshotFixture {}
    readonly property Native.ProjectLoader loader: Native.ProjectLoader {}
    property var task
    property var observed
    function argument(name) { const a=Qt.application.arguments; return a[a.indexOf(name)+1]; }
    function verify(ok, code) { if (!ok) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event:"test_failure",case:"project_snapshot_items",
            code:typeof error === "string" ? error : "qml_exception", observed,
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function loaded() {
        const scene = Native.ProjectInfo.scene;
        const rows = fixture.items(scene);
        observed = rows;
        verify(rows && rows.length === 1, "native_tree_roots");
        const root = rows[0];
        let part;
        if (argument("--technology") === "cage") {
            verify(root.kind === 1 && root.geometryKind === 0 && root.name === "Cage λ"
                && root.children.length === 1 && root.edits.length === 0, "cage_root");
            part = root.children[0];
        } else {
            part = root;
            // Server label operations bake their geometry. The live editor
            // suite checks real saved interactive label-history records.
            verify(part.edits.length === 0, "baked_labels_have_no_interactive_rows");
        }
        verify(part.kind === 0 && part.geometryKind === -1 && part.name === "Cube λ"
            && part.children.length === 0 && part.visible, "native_part_fields");
        verify(Array.from(scene.modelIds).some(id => String(part.id) === String(id)), "native_part_identity");
        verify(part.inside === scene.allVisibleModelsAreInBuildVolume, "native_part_bounds");
        verify(part.selected === (scene.selectedModelCount > 0), "native_part_selection");
        verify(Number.isInteger(part.locking), "native_part_locking");
        Qt.exit(0);
    }
    Component.onCompleted: {
        try {
            task = loader.createTask(argument("--source-url"));
            task.returning.connect(status => {
                try { verify(status === Task.I_Task.Succeeded && loader.applyResult(), "load"); loaded(); }
                catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
    readonly property Timer deadline: Timer { interval:120000; running:true; onTriggered:check.fail("deadline") }
}
