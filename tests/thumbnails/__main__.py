"""Verify native OpenGL preview output and empty-scene thumbnail behavior."""

from __future__ import annotations

import binascii
import os
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


def verify_png(path: Path) -> None:
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise Failure("invalid_png_signature", file=str(path))
    position = 8
    compressed = bytearray()
    channels = 0
    dimensions: tuple[int, int] | None = None
    ended = False
    while position < len(data):
        size = struct.unpack_from(">I", data, position)[0]
        kind = data[position + 4 : position + 8]
        payload = data[position + 8 : position + 8 + size]
        checksum = struct.unpack_from(">I", data, position + 8 + size)[0]
        if binascii.crc32(kind + payload) != checksum:
            raise Failure(
                "png_chunk_crc", file=str(path), offset=position, chunk=kind.hex()
            )
        if kind == b"IHDR":
            width, height, depth, color, compression, filters, interlace = (
                struct.unpack(">IIBBBBB", payload)
            )
            # The SDK fits the projected bounds into its 820-pixel square.
            if (
                min(width, height) <= 0
                or max(width, height) != 820
                or (depth, compression, filters, interlace) != (8, 0, 0, 0)
            ):
                raise Failure(
                    "thumbnail_defaults",
                    file=str(path),
                    width=width,
                    height=height,
                    depth=depth,
                )
            dimensions = width, height
            channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color]
        elif kind == b"IDAT":
            compressed.extend(payload)
        elif kind == b"IEND":
            ended = True
        position += size + 12
    if (
        not ended
        or not channels
        or dimensions is None
        or len(zlib.decompress(compressed))
        != dimensions[1] * (dimensions[0] * channels + 1)
    ):
        raise Failure(
            "png_pixel_data", file=str(path), dimensions=dimensions, channels=channels
        )


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="preform-thumbnails-") as directory:
        root = Path(directory)
        environment = os.environ.copy()
        environment["XDG_CONFIG_HOME"] = directory
        preview = root / "preview-λ.png"
        empty = root / "empty.png"
        project = root / "previews.form"
        result = subprocess.run(
            [
                str(args.binary.resolve()),
                "--resources",
                str(args.resources.resolve()),
                "--vendor-library",
                str(args.vendor_library.resolve()),
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--preview-url",
                preview.as_uri(),
                "--empty-preview-url",
                empty.as_uri(),
                "--project-url",
                project.as_uri(),
            ],
            env=environment,
            check=False,
            capture_output=True,
            text=True,
            timeout=60,
        )
        checked(result, "thumbnails")
        verify_png(preview)
        if empty.exists():
            raise Failure("empty_scene_wrote_preview", file=str(empty))
        if not project.is_file() or project.stat().st_size == 0:
            raise Failure("thumbnail_project_missing", file=str(project))


if __name__ == "__main__":
    run_case("thumbnails", main)
