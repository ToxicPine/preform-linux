"""Verify native replacement geometry, support placement, and undoable adoption."""

import subprocess
import sys
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form", required=True)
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
        "--target-form",
        args.target_form,
    ]
    cases = (
        "changed",
        "identical",
        "warning",
        "empty",
        "cancel",
        "cancel_running",
        "lifetime",
    )
    selected = [case for case in cases if args.case in (None, case)]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    with tempfile.TemporaryDirectory(prefix="preform-place-supports-") as directory:
        for case in selected:
            root = Path(directory) / case
            root.mkdir()
            source = fixtures(
                root, 10 if case == "identical" else 1 if case == "warning" else 12
            )[0]
            checked(
                subprocess.run(
                    [*command, "--source-url", source.as_uri(), "--case", case],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "place_supports_" + case,
            )


if __name__ == "__main__":
    run("place_supports", main)
