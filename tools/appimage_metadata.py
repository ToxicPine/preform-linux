"""Write or inspect the standard ELF update-information section of an AppImage."""

from __future__ import annotations

import io
import json
import sys
from pathlib import Path
from typing import BinaryIO, TypedDict

if __package__:
    from .cli import Parser
else:
    from cli import Parser
from elftools.common.exceptions import ELFError
from elftools.elf.elffile import ELFFile


class Metadata(TypedDict):
    architecture: str
    update_information: str
    squashfs_offset: int
    has_squashfs: bool


def metadata(stream: BinaryIO) -> tuple[Metadata, int, int]:
    stream.seek(8)
    if stream.read(3) != b"AI\x02":
        raise ValueError("not_type2_appimage")
    elf = ELFFile(stream)
    section = elf.get_section_by_name(".upd_info")
    if section is None:
        raise ValueError("update_section_missing")
    offset, size = int(section["sh_offset"]), int(section["sh_size"])
    end = int(elf.header["e_shoff"]) + int(elf.header["e_shentsize"]) * int(
        elf.header["e_shnum"]
    )
    for segment in elf.iter_segments():
        end = max(end, int(segment["p_offset"]) + int(segment["p_filesz"]))
    for item in elf.iter_sections():
        if item["sh_type"] != "SHT_NOBITS":
            end = max(end, int(item["sh_offset"]) + int(item["sh_size"]))
    stream.seek(end)
    has_squashfs = stream.read(4) == b"hsqs"
    return (
        {
            "architecture": str(elf.get_machine_arch()),
            "update_information": section.data().split(b"\0", 1)[0].decode(),
            "squashfs_offset": end,
            "has_squashfs": has_squashfs,
        },
        offset,
        size,
    )


def main() -> None:
    parser = Parser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    inspect = commands.add_parser("inspect")
    inspect.add_argument("image", type=Path)
    inject = commands.add_parser("inject")
    inject.add_argument("runtime", type=Path)
    inject.add_argument("output", type=Path)
    inject.add_argument("update_information")
    args = parser.parse_args()
    if args.command == "inspect":
        with args.image.open("rb") as stream:
            fields, _, _ = metadata(stream)
        print(json.dumps(fields, sort_keys=True))
        return
    original = args.runtime.read_bytes()
    _, offset, size = metadata(io.BytesIO(original))
    blob = bytearray(original)
    info = args.update_information.encode()
    if not info or any(character in info for character in (b"\0", b"\n", b"\r")):
        raise ValueError("invalid_update_information")
    if len(info) >= size:
        raise ValueError("update_information_too_long")
    blob[offset : offset + size] = info.ljust(size, b"\0")
    args.output.write_bytes(blob)
    args.output.chmod(0o755)


if __name__ == "__main__":
    try:
        main()
    except ELFError, UnicodeError:
        json.dump(
            {"event": "appimage_error", "code": "invalid_elf_metadata"}, sys.stderr
        )
        sys.stderr.write("\n")
        raise SystemExit(1) from None
    except ValueError as error:
        json.dump({"event": "appimage_error", "code": str(error)}, sys.stderr)
        sys.stderr.write("\n")
        raise SystemExit(1) from None
    except OSError as error:
        json.dump(
            {"event": "appimage_error", "code": "file_io_error", "errno": error.errno},
            sys.stderr,
        )
        sys.stderr.write("\n")
        raise SystemExit(1) from None
