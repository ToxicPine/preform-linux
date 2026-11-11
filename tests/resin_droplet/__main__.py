"""Compare real Wayland droplet captures with upstream SVG reference images."""

from __future__ import annotations

import os
import shutil
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def paeth(left: int, above: int, corner: int) -> int:
    value = left + above - corner
    distances = (abs(value - left), abs(value - above), abs(value - corner))
    return (left, above, corner)[distances.index(min(distances))]


def pixels(path: Path) -> tuple[int, int, bytes]:
    """Decode Qt's noninterlaced 8-bit RGB/RGBA captures using the PNG filters."""
    blob = path.read_bytes()
    if blob[:8] != b"\x89PNG\r\n\x1a\n":
        raise Failure("png_signature", file=path.name)
    offset = 8
    compressed = bytearray()
    width = height = channels = 0
    while offset < len(blob):
        if offset + 12 > len(blob):
            raise Failure("png_chunk_header", file=path.name)
        length, tag = struct.unpack_from(">I4s", blob, offset)
        if offset + length + 12 > len(blob):
            raise Failure("png_chunk_size", file=path.name)
        payload = blob[offset + 8 : offset + 8 + length]
        if tag == b"IHDR":
            if length != 13:
                raise Failure("png_header", file=path.name)
            width, height, depth, color, compression, filtering, interlace = (
                struct.unpack(">IIBBBBB", payload)
            )
            if (
                depth != 8
                or color not in (2, 6)
                or any((compression, filtering, interlace))
            ):
                raise Failure("png_layout", file=path.name)
            channels = 4 if color == 6 else 3
        elif tag == b"IDAT":
            compressed.extend(payload)
        offset += length + 12
    try:
        decoded = zlib.decompress(compressed)
    except zlib.error as error:
        raise Failure("png_compression", file=path.name) from error
    stride = width * channels
    if not stride or len(decoded) != height * (stride + 1):
        raise Failure("png_size", file=path.name)
    previous = bytearray(stride)
    result = bytearray()
    for y in range(height):
        start = y * (stride + 1)
        mode = decoded[start]
        row = bytearray(decoded[start + 1 : start + 1 + stride])
        for x in range(stride):
            left = row[x - channels] if x >= channels else 0
            above = previous[x]
            corner = previous[x - channels] if x >= channels else 0
            match mode:
                case 0:
                    delta = 0
                case 1:
                    delta = left
                case 2:
                    delta = above
                case 3:
                    delta = (left + above) // 2
                case 4:
                    delta = paeth(left, above, corner)
                case _:
                    raise Failure("png_filter", file=path.name, mode=mode)
            row[x] = (row[x] + delta) & 255
        for x in range(0, stride, channels):
            alpha = row[x + 3] if channels == 4 else 255
            # Preserve alpha and premultiply RGB so hidden transparent bytes
            # do not matter, while edges are checked on any background.
            result.extend((value * alpha + 127) // 255 for value in row[x : x + 3])
            result.append(alpha)
        previous = row
    return width, height, bytes(result)


def compare(directory: Path) -> None:
    captures: list[bytes] = []
    for phase in range(6):
        actual_path = directory / f"{phase}-actual.png"
        reference_path = directory / f"{phase}-reference.png"
        width, height, actual = pixels(actual_path)
        other_width, other_height, expected = pixels(reference_path)
        if (width, height) != (128, 64) or (width, height) != (
            other_width,
            other_height,
        ):
            raise Failure("capture_dimensions", phase=phase)
        differences = [
            abs(left - right) for left, right in zip(actual, expected, strict=True)
        ]
        if max(differences) > 3:
            diagnostics = Path(tempfile.mkdtemp(prefix="preform-test-resin_droplet-"))
            shutil.copy2(actual_path, diagnostics)
            shutil.copy2(reference_path, diagnostics)
            raise Failure(
                "render_pixels",
                phase=phase,
                maximum=max(differences),
                diagnostics=str(diagnostics),
            )
        if not any(actual[3::4]):
            raise Failure("empty_render", phase=phase)
        captures.append(actual)
    if captures[0] != captures[2] or captures[1] != captures[5]:
        raise Failure("material_icon_selection")
    if captures[0] == captures[1] or captures[3] == captures[4]:
        raise Failure("paint_did_not_update")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-droplet-") as temporary:
        root = Path(temporary)
        captures = root / "captures"
        captures.mkdir()
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    Path(__file__).with_name("main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--capture-directory",
                    str(captures),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "QML_XHR_ALLOW_FILE_READ": "1",
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                    "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                    + ";qml.debug=false;qml.info=false",
                },
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "resin_droplet",
            silent_stderr=True,
        )
        compare(captures)


if __name__ == "__main__":
    run("resin_droplet", main)
