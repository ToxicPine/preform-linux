"""Verify real error-dialog acknowledgement imports only valid native models."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Parser, checked, run

CASES = (
    "partial",
    "partial_repair",
    "partial_small",
    "partial_large",
    "partial_group",
    "all_invalid",
    "all_invalid_group",
    "headless",
    "reload",
    "silent_reload",
    "reset",
    "change_target",
    "original_partial",
    "original_headless",
    "original_all_invalid",
    "original_close_dialog",
    "original_reload",
    "original_silent_reload",
)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--target-form", type=Path, required=True)
    parser.add_argument("--case", choices=CASES)
    args = parser.parse_args()
    assets = Path(__file__).parent
    with tempfile.TemporaryDirectory(prefix="morpfer-import-partial-") as directory:
        for case in (args.case,) if args.case else CASES:
            root = Path(directory) / case
            root.mkdir()
            size = (
                1
                if case == "partial_small"
                else 1000
                if case == "partial_large"
                else 10
            )
            complete, broken, _, invalid = fixtures(root, size)
            good = (
                broken
                if case == "partial_repair"
                else root / "missing.stl"
                if "all_invalid" in case
                else complete
            )
            target = root / "initial.form"
            shutil.copyfile(args.target_form.resolve(), target)
            command = [str(args.binary.resolve())]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        assets.joinpath("main.qml").resolve().as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--target-form",
                        target.as_uri(),
                        "--invalid-url",
                        invalid.as_uri(),
                        "--valid-url",
                        good.as_uri(),
                        "--size",
                        str(size),
                        "--case",
                        case,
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
                    timeout=180,
                    check=False,
                ),
                "import_partial_" + case,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("import_partial", main)
