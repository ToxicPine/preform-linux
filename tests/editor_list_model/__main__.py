"""Verify editor list rows and delegates against the real SDK with isolated settings."""

import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--row", action="store_true")
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    case = "editor_row" if args.row else "editor_list_model"
    qml = Path(__file__).parent / ("row/main.qml" if args.row else "main.qml")
    with tempfile.TemporaryDirectory(prefix="preform-editor-list-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    qml.resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                    "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                    + ";qml.debug=false;qml.info=false",
                },
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            case,
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("editor_list_model", main)
