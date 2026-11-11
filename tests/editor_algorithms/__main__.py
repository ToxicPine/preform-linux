"""Verify native algorithm-list mutations, state and persistence across SDK restarts."""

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
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-algorithms-") as directory:
        root = Path(directory)
        readonly = root / "read-only"
        readonly.mkdir(mode=0o500)
        try:
            for mode in ("write", "verify"):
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
                            "--test-root",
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
                        },
                        capture_output=True,
                        text=True,
                        timeout=180,
                        check=False,
                    ),
                    f"editor_algorithms_{mode}",
                    silent_stderr=True,
                )
        finally:
            readonly.chmod(0o700)


if __name__ == "__main__":
    run("editor_algorithms", main)
