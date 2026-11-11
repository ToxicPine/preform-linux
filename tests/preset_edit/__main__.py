"""Verify dental preset serialization without a display or the SDK."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--qml-binary", type=Path)
    parser.add_argument("--resources", type=Path)
    parser.add_argument("--vendor-library", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-preset-edit-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [*command, str(root)],
                capture_output=True,
                text=True,
                check=False,
                timeout=30,
            ),
            "preset_edit",
            silent_stderr=True,
        )
        if args.qml_binary is None:
            return
        if args.resources is None or args.vendor_library is None:
            raise Failure("missing_sdk_input")
        qml_command = [str(args.qml_binary.resolve())]
        if args.runner is not None:
            qml_command.insert(0, str(args.runner.resolve()))
        environment = os.environ | {
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_CACHE_HOME": str(root / "cache"),
            "PREFORM_CRASH_DSN": "",
        }
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")
        completed = subprocess.run(
            [
                *qml_command,
                "--resources",
                str(args.resources.resolve()),
                "--vendor-library",
                str(args.vendor_library.resolve()),
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--test-root",
                root.as_uri() + "/",
            ],
            env=environment,
            capture_output=True,
            text=True,
            timeout=180,
            check=False,
        )
        try:
            checked(completed, "preset_edit_sdk", silent_stderr=True)
        except Failure as failure:
            if (root / "native.ini").exists():
                shutil.copyfile(
                    root / "native.ini",
                    Path(str(failure.details["diagnostics"])) / "native.ini",
                )
            raise


if __name__ == "__main__":
    run("preset_edit", main)
