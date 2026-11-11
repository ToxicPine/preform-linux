"""Verify private reload scenes and the original support-replacement workflow."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Parser, checked, run

CASES = (
    "normal",
    "identical",
    "small",
    "large",
    "repair",
    "ignore_repair",
    "cancel",
    "invalid",
    "silent",
    "silent_invalid",
    "silent_mixed",
    "capture",
    "original",
    "original_silent",
    "original_identical",
)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form", type=Path, required=True)
    parser.add_argument("--case", choices=CASES)
    args = parser.parse_args()
    cases = (args.case,) if args.case else CASES
    with tempfile.TemporaryDirectory(prefix="morpfer-import-reload-") as directory:
        for case in cases:
            root = Path(directory) / case
            root.mkdir()
            target = root / "initial.form"
            shutil.copyfile(args.target_form.resolve(), target)
            size = (
                1
                if case == "small"
                else 1000
                if case == "large"
                else 10
                if "identical" in case
                else 12
            )
            complete, broken, _, invalid = fixtures(root, size)
            source = (
                broken
                if case in ("repair", "ignore_repair")
                else invalid
                if case in ("invalid", "silent_invalid")
                else complete
            )
            command = [str(args.binary.resolve())]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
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
                        "--target-form",
                        target.as_uri(),
                        "--source-url",
                        source.as_uri(),
                        "--invalid-url",
                        invalid.as_uri(),
                        "--case",
                        case,
                        "--size",
                        str(size),
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "QML_IMPORT_PATH": str(args.fixture_root.resolve())
                        + os.pathsep
                        + os.environ.get("QML_IMPORT_PATH", ""),
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                    },
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=180,
                ),
                "import_reload_" + case,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("import_reload", main)
