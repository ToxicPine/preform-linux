"""Exercise native mesh reading, repair detection and private imported scenes."""

import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def fixtures(root: Path, size: float = 10.0) -> tuple[Path, Path, Path, Path]:
    vertices = ((0.0, 0.0, 0.0), (size, 0.0, 0.0), (0.0, size, 0.0), (0.0, 0.0, size))
    faces = ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3))
    complete, broken = root / "tetrahedron-λ.stl", root / "open.stl"
    for path, mesh_faces in ((complete, faces), (broken, faces[1:])):
        data = bytearray(80) + struct.pack("<I", len(mesh_faces))
        for a, b, c in mesh_faces:
            data.extend(
                struct.pack(
                    "<12fH", 0, 0, 0, *vertices[a], *vertices[b], *vertices[c], 0
                )
            )
        path.write_bytes(data)
    obj = root / "tetrahedron.obj"
    obj.write_text(
        "o Tetrahedron\n"
        + "".join("v " + " ".join(map(str, vertex)) + "\n" for vertex in vertices)
        + "".join(f"f {a + 1} {b + 1} {c + 1}\n" for a, b, c in faces)
    )
    invalid = root / "invalid.stl"
    invalid.write_bytes(b"This is not a mesh")
    return complete, broken, obj, invalid


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form")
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
        command += ["--runner", str(args.runner)]
    command += [
        "--",
        "--resources",
        str(args.resources),
        "--vendor-library",
        str(args.vendor_library),
    ]
    with tempfile.TemporaryDirectory(prefix="preform-model-loader-") as directory:
        complete, broken, obj, invalid = fixtures(Path(directory))
        cases = [
            (complete, []),
            (obj, []),
            (broken, ["--broken"]),
            (invalid, ["--invalid"]),
            (complete, ["--cancel"]),
            (complete, ["--remote"]),
        ]
        if args.target_form is not None:
            cases.append((complete, ["--target-form", args.target_form]))
        for path, options in cases:
            checked(
                subprocess.run(
                    [*command, "--source-url", path.as_uri(), *options],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "model_loader_"
                + path.suffix.removeprefix(".")
                + "_"
                + "_".join(
                    option.removeprefix("--")
                    for option in options
                    if option.startswith("--")
                ),
            )


if __name__ == "__main__":
    run("model_loader", main)
