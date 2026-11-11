"""Verify scan import bypasses repair and ignores failed models without scene loss."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Parser, checked, run

CASES = (
    "normal",
    "open",
    "invalid",
    "mixed",
    "small",
    "large",
    "cancel",
    "multibody",
    "original_normal",
    "original_open",
    "original_invalid",
    "original_mixed",
    "original_multibody",
)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form", type=Path)
    parser.add_argument("--case", choices=CASES)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="morpfer-import-scan-") as directory:
        for case in (args.case,) if args.case else CASES:
            root = Path(directory) / case
            root.mkdir()
            mode = case.removeprefix("original_")
            size = 1 if mode == "small" else 1000 if mode == "large" else 10
            complete, broken, _, invalid = fixtures(root, size)
            source = (
                broken if mode == "open" else invalid if mode == "invalid" else complete
            )
            if mode == "multibody":
                source = root / "source.3mf"
                shutil.copyfile(
                    Path(__file__).with_name("multibody") / source.name, source
                )
            command = [str(args.binary.resolve())]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
            arguments = [
                "--source-url",
                source.as_uri(),
                "--invalid-url",
                invalid.as_uri(),
                "--case",
                case,
                "--size",
                str(size),
            ]
            if args.target_form:
                target = root / "initial.form"
                shutil.copyfile(args.target_form.resolve(), target)
                arguments += ["--target-form", target.as_uri()]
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
                        *arguments,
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
                    timeout=150,
                ),
                "import_scan_" + case,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("import_scan", main)
