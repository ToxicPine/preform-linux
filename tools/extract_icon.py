#!/usr/bin/env python3
"""Extract the official 512px PNG icon from the locked macOS ICNS asset."""

from __future__ import annotations

import struct
from pathlib import Path

from cli import Parser, run


def extract(source: Path) -> bytes:
    data = source.read_bytes()
    if data[:4] != b"icns" or struct.unpack_from(">I", data, 4)[0] != len(data):
        raise ValueError("invalid ICNS container")
    offset = 8
    while offset < len(data):
        _, size = struct.unpack_from(">4sI", data, offset)
        if size < 8 or offset + size > len(data):
            raise ValueError("invalid ICNS element")
        payload = data[offset + 8 : offset + size]
        if payload.startswith(b"\x89PNG\r\n\x1a\n"):
            width, height = struct.unpack_from(">II", payload, 16)
            if (width, height) == (512, 512):
                return payload
        offset += size
    raise ValueError("official icon has no 512px PNG representation")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.write_bytes(extract(args.source))


if __name__ == "__main__":
    run(main)
