"""Verify the complete original print-settings step and native registry refresh."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    case = Path(__file__).resolve().parent
    command = [
        sys.executable,
        "-m",
        "tests.support.qml",
        "--binary",
        str(args.binary.resolve()),
    ]
    if args.runner is not None:
        command += ["--runner", str(args.runner.resolve())]
    forwarded = [
        "--",
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    for name, qml in (
        ("capabilities", case / "capabilities/main.qml"),
        ("bp2", case / "bp2/main.qml"),
        ("step", case / "main.qml"),
        ("registry", case / "registry/main.qml"),
    ):
        checked(
            subprocess.run(
                [*command, "--qml", str(qml), *forwarded],
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            name,
        )


if __name__ == "__main__":
    run("job_setup_print_step", main)
