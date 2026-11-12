"""Relocate a copied Nix closure into Flatpak's /app without resizing binaries."""

from __future__ import annotations

import json
import mmap
import os
import sys
from pathlib import Path

from cli import Parser

SOURCE = b"/nix/store/"
DESTINATION = b"/app/store/"


def relocate_file(path: Path) -> None:
    if path.stat().st_size == 0:
        return
    with path.open("r+b") as stream, mmap.mmap(stream.fileno(), 0) as data:
        position = data.find(SOURCE)
        while position >= 0:
            data[position : position + len(SOURCE)] = DESTINATION
            position = data.find(SOURCE, position + len(DESTINATION))


def relocate(store: Path) -> None:
    for directory, directories, filenames in os.walk(store):
        for name in [*directories, *filenames]:
            path = Path(directory) / name
            if path.is_symlink():
                target = os.readlink(path)
                relocated = target.replace(SOURCE.decode(), DESTINATION.decode())
                if target != relocated:
                    path.unlink()
                    path.symlink_to(relocated)
            elif path.is_file():
                relocate_file(path)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("store", type=Path)
    args = parser.parse_args()
    if not args.store.is_dir() or args.store.is_symlink():
        raise ValueError("invalid_store_directory")
    relocate(args.store)


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        json.dump({"event": "flatpak_error", "code": str(error)}, sys.stderr)
        sys.stderr.write("\n")
        raise SystemExit(1) from None
    except OSError as error:
        json.dump(
            {"event": "flatpak_error", "code": "file_io_error", "errno": error.errno},
            sys.stderr,
        )
        sys.stderr.write("\n")
        raise SystemExit(1) from None
