#!/usr/bin/env python3
"""Recover Qt metaobject contracts and constructor capabilities from ELF symbols."""

from __future__ import annotations

import json
import struct
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any

if __package__:
    from .cli import Parser, run
else:
    from cli import Parser, run
from elftools.common.exceptions import ELFError
from elftools.elf.elffile import ELFFile
from elftools.elf.relocation import RelocationSection
from elftools.elf.sections import SymbolTableSection


@dataclass(frozen=True)
class Region:
    address: int
    data: bytes


@dataclass(frozen=True)
class ExecutableTls:
    size: int
    alignment: int


def executable_tls(path: Path) -> ExecutableTls:
    """Validate the zero-initialized local-exec TLS retained in the server PIE."""
    with path.open("rb") as stream:
        elf = ELFFile(stream)
        if (
            elf.elfclass != 64
            or not elf.little_endian
            or elf["e_machine"] != "EM_X86_64"
            or elf["e_type"] != "ET_DYN"
        ):
            raise ValueError("unsupported_native_tls_architecture")
        segments = [s for s in elf.iter_segments() if s["p_type"] == "PT_TLS"]
        if len(segments) != 1:
            raise ValueError("native_tls_segment_count")
        tls = segments[0]
        size, alignment = int(tls["p_memsz"]), int(tls["p_align"])
        if (
            tls["p_filesz"] != 0
            or size <= 0
            or alignment <= 0
            or alignment & (alignment - 1)
        ):
            raise ValueError("unsupported_native_tls_layout")
        # Local-exec accesses must all use the executable reservation. A future
        # SDK with its own dynamic TLS accesses would split that state in two.
        for section in elf.iter_sections():
            if not isinstance(section, RelocationSection):
                continue
            symbols = elf.get_section(section["sh_link"])
            for relocation in section.iter_relocations():
                if relocation["r_info_type"] not in (16, 17, 18, 36):
                    continue
                symbol = symbols.get_symbol(relocation["r_info_sym"])
                if relocation["r_info_type"] != 18 or symbol["st_shndx"] != "SHN_UNDEF":
                    raise ValueError("unsupported_native_tls_relocation")
        return ExecutableTls((size + alignment - 1) & -alignment, alignment)


class NativeImage:
    def __init__(self, path: Path) -> None:
        self.regions: list[Region] = []
        self.pointers: dict[int, int] = {}
        self.pointer_symbols: dict[int, str] = {}
        self.symbols: dict[str, int] = {}
        with path.open("rb") as stream:
            elf = ELFFile(stream)
            for section in elf.iter_sections():
                if section["sh_type"] != "SHT_NOBITS" and section["sh_flags"] & 2:
                    self.regions.append(Region(int(section["sh_addr"]), section.data()))
                if (
                    isinstance(section, SymbolTableSection)
                    and section["sh_type"] == "SHT_SYMTAB"
                ):
                    self.symbols.update(
                        (s.name, int(s["st_value"]))
                        for s in section.iter_symbols()
                        if s["st_shndx"] != "SHN_UNDEF"
                    )
                if isinstance(section, RelocationSection):
                    for relocation in section.iter_relocations():
                        if relocation["r_info_type"] == 8:
                            self.pointers[int(relocation["r_offset"])] = int(
                                relocation["r_addend"]
                            )
                        elif relocation["r_info_type"] == 1:
                            symbol = elf.get_section(section["sh_link"]).get_symbol(
                                relocation["r_info_sym"]
                            )
                            self.pointer_symbols[int(relocation["r_offset"])] = (
                                symbol.name
                            )
                            if symbol["st_shndx"] != "SHN_UNDEF":
                                self.pointers[int(relocation["r_offset"])] = int(
                                    symbol["st_value"]
                                ) + int(relocation["r_addend"])

    def read(self, address: int, size: int) -> bytes:
        for region in self.regions:
            if region.address <= address and address + size <= region.address + len(
                region.data
            ):
                start = address - region.address
                return region.data[start : start + size]
        raise ValueError(f"unmapped address {address:#x}")

    def ptr(self, address: int) -> int:
        return int(
            self.pointers.get(address, struct.unpack("<Q", self.read(address, 8))[0])
        )

    def uint(self, address: int) -> int:
        return int(struct.unpack("<I", self.read(address, 4))[0])

    def string(self, base: int, index: int) -> str:
        offset, size = struct.unpack("<II", self.read(base + index * 8, 8))
        return self.read(base + offset, size).decode(errors="replace")

    def metaobject(self, address: int) -> dict[str, Any]:
        strings = self.ptr(address + 8)
        data = self.ptr(address + 16)
        header = struct.unpack("<14I", self.read(data, 56))
        (
            revision,
            class_name,
            info_n,
            info_o,
            method_n,
            method_o,
            property_n,
            property_o,
            enum_n,
            enum_o,
            constructor_n,
            _,
            flags,
            signal_n,
        ) = header
        if not 7 <= revision <= 13:
            raise ValueError(f"unsupported Qt metaobject revision {revision}")

        def name(index: int) -> str:
            return self.string(strings, index)

        info = {
            name(self.uint(data + (info_o + 2 * i) * 4)): name(
                self.uint(data + (info_o + 2 * i + 1) * 4)
            )
            for i in range(info_n)
        }
        properties: list[dict[str, Any]] = []
        for i in range(property_n):
            n, t, f, notify, rev = struct.unpack(
                "<5I", self.read(data + (property_o + 5 * i) * 4, 20)
            )
            properties.append(
                {
                    "name": name(n),
                    "type": name(t & 0x7FFFFFFF) if t & 0x80000000 else t,
                    "flags": f,
                    "notify": notify,
                    "revision": rev,
                }
            )
        methods: list[dict[str, Any]] = []
        for i in range(method_n):
            n, argc, params, tag, f, _ = struct.unpack(
                "<6I", self.read(data + (method_o + 6 * i) * 4, 24)
            )
            types = [self.uint(data + (params + j) * 4) for j in range(argc + 1)]
            methods.append(
                {
                    "name": name(n),
                    "argument_count": argc,
                    "tag": name(tag),
                    "flags": f,
                    "types": [
                        name(t & 0x7FFFFFFF) if t & 0x80000000 else t for t in types
                    ],
                    "argument_names": [
                        name(self.uint(data + (params + argc + 1 + j) * 4))
                        for j in range(argc)
                    ],
                }
            )
        enums: list[dict[str, Any]] = []
        for i in range(enum_n):
            n, alias, f, count, values = struct.unpack(
                "<5I", self.read(data + (enum_o + 5 * i) * 4, 20)
            )
            entries = {
                name(self.uint(data + (values + 2 * j) * 4)): self.uint(
                    data + (values + 2 * j + 1) * 4
                )
                for j in range(count)
            }
            enums.append(
                {"name": name(n), "alias": name(alias), "flags": f, "values": entries}
            )
        return {
            "class": name(class_name),
            "address": address,
            "super_address": self.ptr(address),
            "super_symbol": self.pointer_symbols.get(address, ""),
            "class_info": info,
            "properties": properties,
            "methods": methods,
            "enums": enums,
            "invokable_constructors": constructor_n,
            "flags": flags,
            "signal_count": signal_n,
        }


def main() -> None:
    p = Parser(description=__doc__)
    p.add_argument("binary", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    image = NativeImage(a.binary)
    selected = {
        name: va
        for name, va in image.symbols.items()
        if name.endswith("16staticMetaObjectE")
        or "QMetaTypeInterfaceWrapper" in name
        and name.endswith("8metaTypeE")
    }
    demangled = subprocess.run(
        ["c++filt"],
        input="\n".join(selected) + "\n",
        capture_output=True,
        text=True,
        check=True,
    ).stdout.splitlines()
    classes: dict[str, dict[str, Any]] = {}
    wrappers: dict[str, int] = {}
    failures: list[str] = []
    for (symbol, va), name in zip(selected.items(), demangled, strict=True):
        if name.endswith("::staticMetaObject"):
            try:
                contract = image.metaobject(va)
                contract["symbol"] = symbol
                classes[name.removesuffix("::staticMetaObject")] = contract
            except (ValueError, struct.error) as error:
                failures.append(f"{name}: {error}")
        elif name.startswith("QtPrivate::QMetaTypeInterfaceWrapper<"):
            wrappers[
                name.removeprefix("QtPrivate::QMetaTypeInterfaceWrapper<").removesuffix(
                    ">::metaType"
                )
            ] = va
    for name, contract in classes.items():
        if name + "*" in wrappers:
            contract["pointer_meta_type"] = wrappers[name + "*"]
        if name not in wrappers:
            continue
        va = wrappers[name]
        rev, alignment, size, flags = struct.unpack("<HHII", image.read(va, 12))
        contract["meta_type"] = {
            "address": va,
            "revision": rev,
            "alignment": alignment,
            "size": size,
            "flags": flags,
            "default_constructor": image.ptr(va + 32),
            "destructor": image.ptr(va + 56),
        }
    result = {
        "classes": classes,
        "failures": failures,
    }
    a.output.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    run(main, input_errors=(ELFError,))
