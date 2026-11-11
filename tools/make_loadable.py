#!/usr/bin/env python3
"""Copy the pinned server PIE with DF_1_PIE cleared for the native adapter.

Does not change application code or bypass any licensing check. The original
binary is preserved. The host must reserve its local-exec TLS separately.
Loading a PIE as a library remains unsupported upstream.
"""

from __future__ import annotations

import struct
from pathlib import Path

from cli import Parser, run
from elftools.common.exceptions import ELFError
from elftools.elf.elffile import ELFFile


def main() -> None:
    p = Parser(description=__doc__)
    p.add_argument("input", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    data = bytearray(a.input.read_bytes())
    changed = False
    with a.input.open("rb") as stream:
        elf = ELFFile(stream)
        if elf.elfclass != 64 or not elf.little_endian or elf["e_type"] != "ET_DYN":
            raise ValueError("expected ELF64 little-endian PIE")
        for segment in elf.iter_segments():
            if segment["p_type"] != "PT_DYNAMIC":
                continue
            for offset in range(
                int(segment["p_offset"]),
                int(segment["p_offset"] + segment["p_filesz"]),
                16,
            ):
                tag, value = struct.unpack_from("<QQ", data, offset)
                if tag == 0x6FFFFFFB and value & 0x08000000:
                    struct.pack_into("<Q", data, offset + 8, value & ~0x08000000)
                    changed = True
    if not changed:
        raise ValueError("DF_1_PIE was not present")
    a.output.write_bytes(data)
    a.output.chmod(0o755)


if __name__ == "__main__":
    run(main, input_errors=(ELFError,))
