#!/usr/bin/env python3
"""Recover stripped desktop Qt metaobjects via Mach-O chained resource pointers."""

from __future__ import annotations

import json
import re
import struct
from collections import defaultdict
from pathlib import Path
from typing import Any

from cli import Parser, run
from native_contracts import NativeImage, Region
from recover_qt import Image


class MachoImage(NativeImage):
    def __init__(self, path: Path) -> None:
        image = Image(path)
        image.macho()
        self.blob = image.blob
        self.regions = [
            Region(r.address, image.blob[r.offset : r.offset + r.size])
            for r in image.regions
        ]
        self.pointers = {}
        self.pointer_symbols = {}
        self.symbols = {}
        self.base = min(r.address for r in image.regions)
        self.segments: list[tuple[str, int, int, int]] = []
        (count,) = struct.unpack_from("<I", self.blob, 16)
        offset = 32
        for _ in range(count):
            command, size = struct.unpack_from("<II", self.blob, offset)
            if command == 0x19:
                name = self.blob[offset + 8 : offset + 24].split(b"\0")[0].decode()
                address, _, file_offset, file_size = struct.unpack_from(
                    "<QQQQ", self.blob, offset + 24
                )
                self.segments.append((name, address, file_offset, file_size))
            offset += size

    def ptr(self, address: int) -> int:
        (value,) = struct.unpack("<Q", self.read(address, 8))
        # DYLD_CHAINED_PTR_64_OFFSET: low 36 bits are relative to the image base;
        # bit 63 is an imported binding. Never reinterpret an imported ordinal.
        if not value or value & (1 << 63):
            return 0
        return int(self.base + (value & ((1 << 36) - 1)))

    def virtual(self, file_offset: int) -> int:
        for _, address, offset, size in self.segments:
            if offset <= file_offset < offset + size:
                return address + file_offset - offset
        raise ValueError("unmapped file offset")

    def stringtables(self) -> dict[int, str]:
        result: dict[int, str] = {}
        for match in re.finditer(
            rb"(?:PreForm|knobs|QsLogging|SLog|Ui|UI)::[A-Za-z_][\w:<> ,*&]*\x00",
            self.blob,
        ):
            text = match[0][:-1]
            start = match.start()
            scan = max(0, start - 131072)
            size_bytes = struct.pack("<I", len(text))
            while (entry := self.blob.find(size_bytes, scan, start)) >= 0:
                scan = entry + 4
                base = entry - 4
                (size,) = struct.unpack_from("<I", self.blob, base)
                if base + size != start or not 0 < size < 131072 or size % 8:
                    continue
                result[self.virtual(base)] = text.decode()
        return result

    def recover(self) -> tuple[dict[str, dict[str, Any]], list[str]]:
        tables = self.stringtables()
        references: dict[int, list[int]] = defaultdict(list)
        wanted = {address - self.base for address in tables}
        for name, address, offset, size in self.segments:
            if not name.startswith("__DATA"):
                continue
            for index, (value,) in enumerate(
                struct.iter_unpack("<Q", self.blob[offset : offset + size - size % 8])
            ):
                target = value & ((1 << 36) - 1)
                if value & (1 << 63) == 0 and target in wanted:
                    references[target + self.base].append(address + index * 8)
        classes: dict[str, dict[str, Any]] = {}
        failures: list[str] = []
        for table, name in tables.items():
            for field in references[table]:
                address = field - 8
                try:
                    contract = self.metaobject(address)
                    if contract["class"] == name:
                        classes[name] = contract
                except (ValueError, struct.error, UnicodeError) as error:
                    failures.append(f"{name}: {error}")
        return classes, failures


def main() -> None:
    p = Parser(description=__doc__)
    p.add_argument("binary", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    image = MachoImage(a.binary)
    classes, failures = image.recover()
    a.output.write_text(
        json.dumps(
            {
                "classes": classes,
                "failures": failures,
            },
            indent=2,
        )
        + "\n"
    )


if __name__ == "__main__":
    run(main)
