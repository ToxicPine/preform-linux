#!/usr/bin/env python3
"""Recover Qt resource trees from local ELF/Mach-O vendor binaries."""

from __future__ import annotations

import json
import struct
import zlib
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path

import capstone
import zstandard
from cli import Parser, run
from elftools.common.exceptions import ELFError
from elftools.elf.elffile import ELFFile
from elftools.elf.sections import SymbolTableSection


@dataclass(frozen=True)
class Region:
    address: int
    offset: int
    size: int


@dataclass(frozen=True)
class ResourceGroup:
    tree: int
    names: int
    data: int
    version: int = 3


class Image:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.blob = path.read_bytes()
        self.regions: list[Region] = []
        self.groups: list[ResourceGroup] = []

    def read(self, address: int, length: int) -> bytes:
        for region in self.regions:
            if (
                region.address <= address
                and address + length <= region.address + region.size
            ):
                offset = region.offset + address - region.address
                return self.blob[offset : offset + length]
        raise ValueError(f"unmapped resource address {address:#x}+{length}")

    def elf(self) -> None:
        with self.path.open("rb") as stream:
            elf = ELFFile(stream)
            self.regions = [
                Region(int(s["sh_addr"]), int(s["sh_offset"]), int(s["sh_size"]))
                for s in elf.iter_sections()
                if s["sh_type"] != "SHT_NOBITS"
            ]
            pending: dict[str, int] = {}
            for section in elf.iter_sections():
                if (
                    not isinstance(section, SymbolTableSection)
                    or section["sh_type"] != "SHT_SYMTAB"
                ):
                    continue
                for symbol in section.iter_symbols():
                    name: str = symbol.name
                    if name in (
                        "_ZL16qt_resource_data",
                        "_ZL16qt_resource_name",
                        "_ZL18qt_resource_struct",
                    ):
                        key = name.split("qt_resource_")[1]
                        if key in pending:
                            raise ValueError(
                                "ambiguous ELF Qt resource symbol ordering"
                            )
                        pending[key] = int(symbol["st_value"])
                        if len(pending) == 3:
                            self.groups.append(
                                ResourceGroup(
                                    pending["struct"], pending["name"], pending["data"]
                                )
                            )
                            pending = {}

    def macho(self) -> None:
        blob = self.blob
        if struct.unpack_from("<I", blob)[0] != 0xFEEDFACF:
            raise ValueError("expected a thin little-endian ARM64 Mach-O executable")
        (cpu,) = struct.unpack_from("<I", blob, 4)
        if cpu != 0x100000C:
            raise ValueError("only ARM64 Mach-O resource recovery is supported")
        (count,) = struct.unpack_from("<I", blob, 16)
        offset = 32
        symbols: tuple[int, int, int] | None = None
        indirect: int | None = None
        sections: list[tuple[str, int, int, int, int, int, int]] = []
        for _ in range(count):
            command, size = struct.unpack_from("<II", blob, offset)
            if command == 2:
                so, sn, strings, _ = struct.unpack_from("<IIII", blob, offset + 8)
                symbols = so, sn, strings
            elif command == 0xB:
                (indirect,) = struct.unpack_from("<I", blob, offset + 56)
            elif command == 0x19:
                va, _, file_offset, file_size = struct.unpack_from(
                    "<QQQQ", blob, offset + 24
                )
                if file_size:
                    self.regions.append(Region(va, file_offset, file_size))
                (nsects,) = struct.unpack_from("<I", blob, offset + 64)
                for index in range(nsects):
                    pos = offset + 72 + index * 80
                    name = blob[pos : pos + 16].split(b"\0")[0].decode()
                    address, length, file_pos = struct.unpack_from(
                        "<QQI", blob, pos + 32
                    )
                    flags, first, stride = struct.unpack_from("<III", blob, pos + 64)
                    sections.append(
                        (name, address, length, file_pos, flags, first, stride)
                    )
            offset += size
        if symbols is None or indirect is None:
            raise ValueError("Mach-O has no symbol/stub metadata")
        so, sn, strings = symbols
        names: list[str] = []
        for index in range(sn):
            (name_offset,) = struct.unpack_from("<I", blob, so + index * 16)
            end = blob.index(b"\0", strings + name_offset)
            names.append(blob[strings + name_offset : end].decode(errors="replace"))
        targets: set[int] = set()
        for name, va, length, _, flags, first, stride in sections:
            if flags & 0xFF == 8:
                for index in range(length // stride):
                    (symbol,) = struct.unpack_from(
                        "<I", blob, indirect + (first + index) * 4
                    )
                    if symbol < len(names) and "qRegisterResourceData" in names[symbol]:
                        targets.add(va + index * stride)
        if not targets:
            raise ValueError("could not locate qRegisterResourceData import stub")
        decoder = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_LITTLE_ENDIAN)
        # Decode only short windows preceding calls to the resource registration stub.
        # Generated qrc initializers materialize all four arguments with ADRP/ADD/MOV.
        for name, va, length, file_pos, _, _, _ in sections:
            if name != "__text":
                continue
            for rel in range(0, length - 4, 4):
                (word,) = struct.unpack_from("<I", blob, file_pos + rel)
                if word >> 26 != 0b100101:
                    continue
                imm = word & 0x3FFFFFF
                if imm & (1 << 25):
                    imm -= 1 << 26
                if va + rel + imm * 4 not in targets:
                    continue
                start = max(0, rel - 96)
                registers: dict[str, int] = {}
                for ins in decoder.disasm(
                    blob[file_pos + start : file_pos + rel], va + start
                ):
                    args = ins.op_str.split(", ")
                    if ins.mnemonic in ("adrp", "adr") and len(args) == 2:
                        registers[args[0]] = int(args[1].lstrip("#"), 0)
                    elif (
                        ins.mnemonic == "add"
                        and len(args) == 3
                        and args[2].startswith("#")
                    ):
                        if args[1] in registers:
                            registers[args[0]] = registers[args[1]] + int(
                                args[2][1:], 0
                            )
                    elif ins.mnemonic == "mov" and len(args) == 2:
                        if args[1].startswith("#"):
                            registers[args[0].replace("w", "x", 1)] = int(
                                args[1][1:], 0
                            )
                        elif args[1] in registers:
                            registers[args[0]] = registers[args[1]]
                if all(f"x{i}" in registers for i in range(4)):
                    group = ResourceGroup(
                        registers["x1"],
                        registers["x2"],
                        registers["x3"],
                        registers["x0"],
                    )
                    if group.version in (1, 2, 3) and group not in self.groups:
                        self.groups.append(group)
                else:
                    raise ValueError(
                        f"unrecognized resource initializer at {va + rel:#x}: {registers}"
                    )

    def files(self, group: ResourceGroup) -> Iterator[tuple[str, bytes]]:
        stride = 22 if group.version >= 2 else 14
        seen: set[int] = set()

        def walk(index: int, parent: str) -> Iterator[tuple[str, bytes]]:
            if index in seen:
                raise ValueError("resource tree cycle")
            seen.add(index)
            node = self.read(group.tree + index * stride, stride)
            name_offset, flags = struct.unpack_from(">IH", node)
            (size,) = struct.unpack(">H", self.read(group.names + name_offset, 2))
            name = self.read(group.names + name_offset + 6, size * 2).decode(
                "utf-16-be"
            )
            path = f"{parent}/{name}" if index else ""
            if flags & 2:
                count, first = struct.unpack_from(">II", node, 6)
                if count > 100000:
                    raise ValueError("invalid resource child count")
                for child in range(first, first + count):
                    yield from walk(child, path)
            else:
                (data_offset,) = struct.unpack_from(">I", node, 10)
                (size,) = struct.unpack(">I", self.read(group.data + data_offset, 4))
                payload = self.read(group.data + data_offset + 4, size)
                if flags & 1:
                    payload = zlib.decompress(payload[4:])
                elif flags & 4:
                    payload = zstandard.ZstdDecompressor().decompress(payload)
                yield path, payload

        yield from walk(0, "")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    image = Image(args.binary)
    if image.blob.startswith(b"\x7fELF"):
        image.elf()
    else:
        image.macho()
    args.output.mkdir(parents=True, exist_ok=True)
    records: list[dict[str, str | int]] = []
    for group in image.groups:
        for name, payload in image.files(group):
            relative = Path(name.lstrip("/"))
            if relative.is_absolute() or ".." in relative.parts:
                raise ValueError(f"unsafe resource path: {name}")
            target = args.output / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            if target.exists() and target.read_bytes() != payload:
                raise ValueError(f"conflicting resource paths: {name}")
            target.write_bytes(payload)
            records.append(
                {
                    "path": name,
                    "size": len(payload),
                }
            )
    manifest = {
        "groups": len(image.groups),
        "files": records,
    }
    (args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    run(main, input_errors=(ELFError, zstandard.ZstdError))
