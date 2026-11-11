"""Verify legacy FORM decisions, native supports, and scene command history."""

import subprocess
import sys
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--source-url", required=True)
    args = parser.parse_args()
    command = [
        sys.executable,
        "-m",
        "tests.support.qml",
        "--binary",
        str(args.binary),
        "--qml",
        str(Path(__file__).with_name("main.qml")),
    ]
    if args.runner is not None:
        command.extend(["--runner", str(args.runner)])
    command.extend(
        [
            "--",
            "--resources",
            str(args.resources),
            "--vendor-library",
            str(args.vendor_library),
            "--source-url",
            args.source_url,
        ]
    )
    for options in (
        ["--same"],
        [],
        ["--preserve"],
        ["--cancel"],
        ["--cancel-read"],
        ["--foreign-supports"],
        ["--change-target"],
        ["--scan"],
        ["--headless"],
        ["--empty"],
        ["--empty", "--scan"],
        ["--missing"],
        ["--missing", "--headless"],
    ):
        checked(
            subprocess.run(
                [*command, *options],
                capture_output=True,
                text=True,
                check=False,
                timeout=150,
            ),
            "import_form_state_"
            + "_".join(item.removeprefix("--") for item in options),
        )


if __name__ == "__main__":
    run("import_form_state", main)
