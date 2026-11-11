"""Verify editor saves and native erasure across independent SDK processes."""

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
    with tempfile.TemporaryDirectory(prefix="preform-editor-mutations-") as directory:
        root = Path(directory)
        library = root / "library λ"
        library.mkdir()
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
        }
        for mode in ("write", "erase", "verify"):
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
                        library.as_uri(),
                        "--mode",
                        mode,
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                f"editor_mutations_{mode}",
                silent_stderr=True,
            )
            files = [p for p in library.iterdir() if p.suffix.lower() == ".fps"]
            if mode == "write" and (len(files) != 1 or files[0].stat().st_size == 0):
                raise Failure("profile_file_not_persisted", file_count=len(files))
            if mode != "write" and files:
                raise Failure("erased_profile_file_remains", file_count=len(files))


if __name__ == "__main__":
    run("editor_mutations", main)
