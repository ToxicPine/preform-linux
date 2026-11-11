"""Verify the recovered support factory with native supported-model fixtures."""

import subprocess
import sys
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--source-url", required=True)
    parser.add_argument("--case")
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
        "--source-url",
        args.source_url,
    ]
    cases = (
        "generate",
        "generate_error",
        "existing",
        "existing_error",
        "replacement",
        "clamp",
        "pending",
        "cancel",
    )
    selected = [case for case in cases if args.case in (None, case)]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    for case in selected:
        checked(
            subprocess.run(
                [*command, "--case", case],
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            "support_factory_" + case,
        )


if __name__ == "__main__":
    run("support_factory", main)
