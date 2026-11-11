"""Verify editor erasure state, default replacement and persisted native deletion."""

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
    with tempfile.TemporaryDirectory(prefix="preform-editor-erasure-") as directory:
        root = Path(directory)
        folder = root / "library λ"
        folder.mkdir()
        for mode in ("erase", "verify"):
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
                f"editor_erasure_{mode}",
                silent_stderr=True,
            )
            if any(p.suffix.lower() == ".fps" for p in folder.iterdir()):
                raise Failure("erased_profile_file_remains", mode=mode)


if __name__ == "__main__":
    run("editor_erasure", main)
