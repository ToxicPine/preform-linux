"""Verify desktop profile decisions against a distinct persisted FPS version."""

from __future__ import annotations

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
    parser.add_argument("--source-url", required=True)
    parser.add_argument(
        "--choice",
        choices=("missing", "library", "file", "copy", "cancel"),
        required=True,
    )
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").as_uri(),
        "--source-url",
        args.source_url,
    ]
    with tempfile.TemporaryDirectory(
        prefix="preform-controller-profiles-"
    ) as directory:
        root = Path(directory)
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
        }
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")

        def invoke(choice: str, *options: str) -> None:
            checked(
                subprocess.run(
                    [*command, "--choice", choice, *options],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                f"controller_profiles_{choice}",
            )

        if args.choice != "missing":
            invoke("seed")
            files = list((root / "data").rglob("*.fps"))
            if len(files) != 1:
                raise Failure("seeded_profile_count", count=len(files))
            document: object = json.loads(files[0].read_text())
            metadata = document.get("metadata") if isinstance(document, dict) else None
            if not isinstance(metadata, dict):
                raise Failure("seeded_profile_metadata_invalid")
            version = metadata.get("version")
            if type(version) is not int:
                raise Failure("seeded_profile_version_invalid")
            metadata["version"] = version + 1
            files[0].write_text(
                json.dumps(document, ensure_ascii=False, indent=2) + "\n"
            )
        invoke(args.choice, "--library-ready")


if __name__ == "__main__":
    run("load_controller_profiles", main)
