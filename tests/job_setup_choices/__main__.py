"""Verify original job setup thickness cards, selection inheritance, and locale."""

from __future__ import annotations

import os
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
    for name, qml, locale in (
        ("cards", case / "main.qml", "en_US.UTF-8"),
        ("locale", case / "main.qml", "de_DE.UTF-8"),
        ("adaptive", case / "adaptive/main.qml", "en_US.UTF-8"),
        ("single", case / "single/main.qml", "en_US.UTF-8"),
    ):
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    str(qml),
                    *forwarded,
                    "--decimal-point",
                    "," if name == "locale" else ".",
                ],
                env=os.environ | {"LC_ALL": locale},
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            name,
        )


if __name__ == "__main__":
    run("job_setup_choices", main)
