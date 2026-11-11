"""Verify native source-folder actions and independent FPS export snapshots."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-files-") as directory:
        root = Path(directory)
        (root / "library λ").mkdir()
        for mode in ("files", "verify"):
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        Path(__file__).with_name("main.qml").resolve().as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--test-root",
                        root.as_uri() + "/",
                        "--mode",
                        mode,
                    ],
                    cwd=root,
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                        "QML_IMPORT_PATH": os.pathsep.join(
                            filter(
                                None,
                                (
                                    str(args.fixture_root.resolve()),
                                    os.environ.get("QML_IMPORT_PATH"),
                                ),
                            )
                        ),
                    },
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                f"editor_files_{mode}",
                silent_stderr=True,
            )
        normal = json.loads((root / "normal α.fps").read_text())
        cleared = json.loads((root / "cleared β.fps").read_text())
        for field in ("metadata", "underlying_material", "algorithm_profiles"):
            if normal[field] != cleared[field]:
                raise Failure("export_snapshot_metadata_changed", field=field)
        if normal["public_fields"] == cleared["public_fields"]:
            raise Failure("cleared_export_retained_public_override")
        if len(list((root / "library λ").glob("*.fps"))) != 1:
            raise Failure("removed_source_file_changed")
        if (root / ".fps").exists():
            raise Failure("nonlocal_export_created_cwd_file")


if __name__ == "__main__":
    run("editor_files", main)
