"""Exercise native fit decisions, shrink/ignore, units, and cancellation."""

import math
import struct
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from tests.support import Failure, Parser, checked, run

type Shape = Literal["tetrahedron", "cube", "rod"]


@dataclass(frozen=True)
class Case:
    name: str
    size: float = 1000.0
    shape: Shape = "tetrahedron"
    action: Literal["fit", "ignore", "cancel", "normal", "auto"] = "fit"
    inches: bool = False
    raw_large: bool = True
    post_large: bool = True


def mesh(path: Path, size: float, shape: Shape) -> None:
    if shape in ("cube", "rod"):
        corners = (
            (0, 0, 0),
            (1, 0, 0),
            (1, 1, 0),
            (0, 1, 0),
            (0, 0, 1),
            (1, 0, 1),
            (1, 1, 1),
            (0, 1, 1),
        )
        faces = (
            (0, 2, 1),
            (0, 3, 2),
            (4, 5, 6),
            (4, 6, 7),
            (0, 1, 5),
            (0, 5, 4),
            (1, 2, 6),
            (1, 6, 5),
            (2, 3, 7),
            (2, 7, 6),
            (3, 0, 4),
            (3, 4, 7),
        )
    else:
        corners = ((0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1))
        faces = ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3))
    vertices = tuple((x * size, y * size, z * size) for x, y, z in corners)
    if shape == "rod":
        # A 200 x 20 x 20 mm rod tilted away from every printer axis. Its
        # axis-aligned box exceeds Form 4's short side; its oriented box fits.
        diagonal, transverse, normal = (
            1 / math.sqrt(3),
            1 / math.sqrt(2),
            1 / math.sqrt(6),
        )
        vertices = tuple(
            (
                x * size * diagonal + y * 20 * transverse + z * 20 * normal,
                x * size * diagonal - y * 20 * transverse + z * 20 * normal,
                x * size * diagonal - z * 40 * normal,
            )
            for x, y, z in corners
        )
    data = bytearray(80) + struct.pack("<I", len(faces))
    for a, b, c in faces:
        data.extend(
            struct.pack("<12fH", 0, 0, 0, *vertices[a], *vertices[b], *vertices[c], 0)
        )
    path.write_bytes(data)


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
    cases = [
        Case("fit"),
        Case("ignore", action="ignore"),
        Case("cancel", action="cancel"),
        Case("normal", size=10, action="normal", raw_large=False, post_large=False),
        Case("auto", size=2000, action="auto", post_large=False),
    ]
    if args.target_form is not None:
        cases += [
            Case(
                "oriented_fit",
                size=200,
                shape="rod",
                action="normal",
                raw_large=False,
                post_large=False,
            ),
            Case("units_fit", size=5.5, shape="cube", inches=True, raw_large=False),
            Case(
                "units_ignore",
                size=5.5,
                shape="cube",
                inches=True,
                raw_large=False,
                action="ignore",
            ),
        ]
    selected = [case for case in cases if args.case in (None, case.name)]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    with tempfile.TemporaryDirectory(prefix="preform-model-fit-") as directory:
        for case in selected:
            root = Path(directory) / case.name
            root.mkdir()
            source = root / (case.shape + ".stl")
            mesh(source, case.size, case.shape)
            checked(
                subprocess.run(
                    [
                        *command,
                        "--source-url",
                        source.as_uri(),
                        "--size",
                        str(case.size),
                        "--shape",
                        case.shape,
                        "--action",
                        case.action,
                        "--expected-raw-large",
                        str(case.raw_large).lower(),
                        "--expected-post-large",
                        str(case.post_large).lower(),
                        *(["--inches"] if case.inches else []),
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "model_fit_" + case.name,
            )


if __name__ == "__main__":
    run("model_fit", main)
