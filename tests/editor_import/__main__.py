"""Verify native FPS loading, one-entry cache semantics and source-aware imports."""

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
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-import-") as directory:
        root = Path(directory)
        folder = root / "library λ"
        folder.mkdir()
        corrupt = root / "corrupt.fps"
        corrupt.write_text("invalid FPS data\n")
        for mode in ("prepare", "import", "verify"):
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
                        "--source-directory",
                        folder.as_uri(),
                        "--file-a",
                        (root / "input α.fps").as_uri(),
                        "--file-b",
                        (root / "input β.fps").as_uri(),
                        "--file-c",
                        (root / "input γ.fps").as_uri(),
                        "--missing",
                        (root / "repaired.fps").as_uri(),
                        "--corrupt",
                        corrupt.as_uri(),
                        "--fixture",
                        (root / "fixture.fps").as_uri(),
                        "--newer",
                        (root / "newer.fps").as_uri(),
                        "--invalid-value",
                        (root / "invalid-value.fps").as_uri(),
                        "--unknown-field",
                        (root / "unknown-field.fps").as_uri(),
                        "--mode",
                        mode,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                    },
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                f"editor_import_{mode}",
                silent_stderr=True,
            )
            if mode == "prepare":
                fixture = (root / "fixture.fps").read_text()
                newer = json.loads(fixture)
                newer["metadata"]["schema_version"] += 1
                (root / "newer.fps").write_text(json.dumps(newer))
                for name, key, value in (
                    ("invalid-value", "model_fill_exposure_mJpcm2", -1),
                    ("unknown-field", "future_knob_for_fixture", 0.5),
                ):
                    profile = json.loads(fixture)
                    category = next(
                        (
                            category
                            for category in profile["public_fields"]["categories"]
                            if category["key"] == "Material_Form_4_Family_Print"
                        ),
                        None,
                    )
                    if category is None:
                        raise Failure("native_fixture_category_missing")
                    category["values"][key] = value
                    (root / f"{name}.fps").write_text(json.dumps(profile))
        if len([p for p in folder.iterdir() if p.suffix.lower() == ".fps"]) != 2:
            raise Failure("imported_directory_file_missing")


if __name__ == "__main__":
    run("editor_import", main)
