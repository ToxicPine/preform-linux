"""Verify native job-setup choices for resin, biocompatible, and powder printers."""

from __future__ import annotations

import json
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
    command = [
        sys.executable,
        "-m",
        "tests.support.qml",
        "--binary",
        str(args.binary.resolve()),
        "--qml",
        str(Path(__file__).with_name("main.qml")),
    ]
    if args.runner is not None:
        command += ["--runner", str(args.runner.resolve())]
    command += [
        "--",
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    cases: tuple[tuple[str, str, list[str], str, float], ...] = (
        ("form4", "FORM-4-0", [], "FLGPBK05", 0.025),
        ("form4b", "FORM-4-0", ["BiocompatibleMaterials"], "FLGPBK05", 0.025),
        ("fuse", "FS30-1-0", [], "FLP12W01", 0.11),
    )
    for name, machine, capabilities, material, thickness in cases:
        checked(
            subprocess.run(
                [
                    *command,
                    "--machine",
                    machine,
                    "--capabilities",
                    json.dumps(capabilities),
                    "--material",
                    material,
                    "--thickness",
                    str(thickness),
                ],
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            name,
        )
    custom = command.copy()
    custom[custom.index("--qml") + 1] = str(Path(__file__).parent / "custom/main.qml")
    checked(
        subprocess.run(
            custom, capture_output=True, text=True, check=False, timeout=150
        ),
        "custom",
    )


if __name__ == "__main__":
    run("print_setting_catalog", main)
