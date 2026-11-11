"""Verify the linked executable isolates the SDK's local-exec thread storage."""

from pathlib import Path

from elftools.elf.elffile import ELFFile

from tests.support import Failure, Parser, run
from tools.native_contracts import executable_tls


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    args = parser.parse_args()
    layout = executable_tls(args.vendor_library)
    with args.binary.open("rb") as stream:
        elf = ELFFile(stream)
        segments = [s for s in elf.iter_segments() if s["p_type"] == "PT_TLS"]
        reservation = elf.get_section_by_name(".morpfer_sdk_tls")
        symbols = elf.get_section_by_name(".symtab")
        if len(segments) != 1 or reservation is None or symbols is None:
            raise Failure("native_tls_reservation_missing")
        tls = segments[0]
        start = int(reservation["sh_addr"]) - int(tls["p_vaddr"])
        end = start + int(reservation["sh_size"])
        if (
            reservation["sh_type"] != "SHT_NOBITS"
            or reservation["sh_size"] != layout.size
            or reservation["sh_addralign"] < layout.alignment
            or end != int(tls["p_memsz"])
            or end % int(tls["p_align"])
            or start < int(tls["p_filesz"])
        ):
            raise Failure("native_tls_reservation_layout")
        found = False
        for symbol in symbols.iter_symbols():
            if (
                symbol["st_info"]["type"] != "STT_TLS"
                or symbol["st_shndx"] == "SHN_UNDEF"
            ):
                continue
            offset, size = int(symbol["st_value"]), int(symbol["st_size"])
            if symbol.name == "preform_sdk_tls":
                found = offset == start and size == layout.size
            elif offset < end and offset + size > start:
                raise Failure("native_tls_overlaps_host", symbol=symbol.name)
        if not found:
            raise Failure("native_tls_symbol_mismatch")


if __name__ == "__main__":
    run("native_tls", main)
