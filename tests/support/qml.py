"""Run a QML case with isolated settings, silent stdout, and JSON failures."""

import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--qml", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args, arguments = parser.parse_known_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    forwarded = arguments[1:] if arguments[:1] == ["--"] else arguments
    with tempfile.TemporaryDirectory(prefix="preform-qml-") as directory:
        root = Path(directory)
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
        }
        result = subprocess.run(
            [*command, "--qml", args.qml.resolve().as_uri(), *forwarded],
            env=environment,
            capture_output=True,
            text=True,
            timeout=120,
            check=False,
        )
        checked(result, args.qml.parent.name)


if __name__ == "__main__":
    run("qml", main)
