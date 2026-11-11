"""Verify immutable editor tabs and their QML value semantics without the SDK."""

import subprocess
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    checked(
        subprocess.run(
            command, capture_output=True, text=True, check=False, timeout=30
        ),
        "source_tabs",
        silent_stderr=True,
    )


if __name__ == "__main__":
    run("editor_source_tabs", main)
