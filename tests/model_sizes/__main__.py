"""Check the native desktop inches heuristic at its float32 boundary."""

import struct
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
    parser.add_argument("--target-form")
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
    ]
    if args.target_form is not None:
        command += ["--target-form", args.target_form]
    # The pinned upstream threshold lies between these adjacent float32 mesh
    # coordinates. Exercise both sides without rounding the decision in QML.
    threshold = 5.905511811
    bits = struct.unpack("<I", struct.pack("<f", threshold))[0]
    below = struct.unpack("<f", struct.pack("<I", bits - 1))[0]
    above = struct.unpack("<f", struct.pack("<I", bits))[0]
    assert below < threshold < above
    cases = (
        ("small", 1.0, True, False, False, 1.0),
        ("below_boundary", below, True, False, False, 1.0),
        ("above_boundary", above, False, False, False, 1.0),
        ("normal", 10.0, False, False, False, 1.0),
        ("inches", 1.0, False, True, False, 25.4),
        ("staged_small", 1.0, True, False, True, 1.0),
        ("staged_normal", 10.0, False, False, True, 1.0),
        ("staged_inches", 1.0, False, True, True, 25.4),
        # Upstream post-processing grows this 0.2 mm mesh to 20 mm before
        # offering inches conversion. It must not receive a second scale job.
        ("staged_tiny_auto_scaled", 0.2, False, False, True, 100.0),
    )
    selected = [case for case in cases if args.case in (None, case[0])]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    with tempfile.TemporaryDirectory(prefix="preform-model-sizes-") as directory:
        for name, size, expected, inches, staged, scale in selected:
            root = Path(directory) / name
            root.mkdir()
            complete, _, _, _ = fixtures(root, size)
            checked(
                subprocess.run(
                    [
                        *command,
                        "--source-url",
                        complete.as_uri(),
                        "--expected-small",
                        str(expected).lower(),
                        "--expected-read-small",
                        str(size < threshold).lower(),
                        "--expected-scale",
                        str(scale),
                        "--size",
                        str(size),
                        *(["--inches"] if inches else []),
                        *(["--staged"] if staged else []),
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "model_sizes_" + name,
            )


if __name__ == "__main__":
    run("model_sizes", main)
