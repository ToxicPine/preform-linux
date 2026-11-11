"""Verify native FPS conflict classification and typed dialog value lifetimes."""

import json
import os
import subprocess
import tempfile
import uuid
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def variants(root: Path) -> None:
    custom = (root / "custom.fps").read_text()
    official = (root / "official.fps").read_text()
    for name, original, field, value in (
        ("custom-changed", custom, "description", "Incoming file description"),
        ("custom-new", custom, "id", "{" + str(uuid.uuid4()) + "}"),
        (
            "custom-newer",
            custom,
            "version",
            json.loads(custom)["metadata"]["version"] + 1,
        ),
        ("official-renamed", official, "name", "Renamed built-in metadata"),
        (
            "official-version",
            official,
            "version",
            json.loads(official)["metadata"]["version"] + 1,
        ),
    ):
        profile = json.loads(original)
        profile["metadata"][field] = value
        (root / f"{name}.fps").write_text(json.dumps(profile))
    profile = json.loads(official)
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
    category["values"]["model_fill_exposure_mJpcm2"] = 60.0
    (root / "official-content.fps").write_text(json.dumps(profile))
    for name in ("capabilities", "unknown"):
        profile = json.loads((root / f"{name}.fps").read_text())
        profile["metadata"]["source"] = json.loads(official)["metadata"]["source"]
        (root / f"{name}.fps").write_text(json.dumps(profile))
        if name == "capabilities":
            content = json.loads(json.dumps(profile))
            for category in content["public_fields"]["categories"]:
                if category["key"] == "Material_Form_4_Family_Print":
                    category["values"]["model_fill_exposure_mJpcm2"] = 60.0
                    break
            else:
                raise Failure("native_capability_fixture_category_missing")
            (root / "capabilities-content.fps").write_text(json.dumps(content))
            profile["metadata"]["version"] += 1
            (root / "capabilities-version.fps").write_text(json.dumps(profile))


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--fixture-root", type=Path, required=True)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-conflicts-") as directory:
        root = Path(directory)
        (root / "library λ").mkdir()
        (root / "corrupt.fps").write_text("invalid FPS data\n")
        for mode in ("prepare", "query", "verify"):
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
                        "--fixture-root",
                        root.as_uri() + "/",
                        "--mode",
                        mode,
                    ],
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
                    timeout=240,
                    check=False,
                ),
                f"editor_conflicts_{mode}",
                silent_stderr=True,
            )
            if mode == "prepare":
                variants(root)


if __name__ == "__main__":
    run("editor_conflicts", main)
