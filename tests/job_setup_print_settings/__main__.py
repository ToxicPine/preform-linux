"""Verify native print-setting cards through the original QML grid."""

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
    for name, machine, material, thickness in (
        ("form4", "FORM-4-0", "FLGPBK05", "0.025"),
        ("fuse", "FS30-1-0", "FLP12W01", "0.11"),
    ):
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    str(case / "main.qml"),
                    *forwarded,
                    "--machine",
                    machine,
                    "--material",
                    material,
                    "--thickness",
                    thickness,
                ],
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            name,
        )
    checked(
        subprocess.run(
            [*command, "--qml", str(case / "custom/main.qml"), *forwarded],
            capture_output=True,
            text=True,
            check=False,
            timeout=150,
        ),
        "custom",
    )


if __name__ == "__main__":
    run("job_setup_print_settings", main)
