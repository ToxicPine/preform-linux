"""Recover the desktop's inline droplet SVG from the pinned executable."""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from pathlib import Path

if __package__:
    from .cli import Parser, run
else:
    from cli import Parser, run


def droplet_template(blob: bytes) -> bytes:
    candidates: set[bytes] = set()
    for match in re.finditer(rb"<svg\b[^\x00]*?</svg>\x00", blob):
        svg = match[0][:-1]
        if svg.count(b"%1") != 1:
            continue
        try:
            root = ET.fromstring(svg)
        except ET.ParseError:
            continue
        if (
            root.tag == "{http://www.w3.org/2000/svg}svg"
            and root.get("viewBox") == "0 0 16 16"
            and root.get("width") == root.get("height") == "16"
            and sorted(
                node.get("fill", "")
                for node in root.findall(".//{http://www.w3.org/2000/svg}path")
            )
            == ["#000", "%1"]
        ):
            candidates.add(svg)
    if len(candidates) != 1:
        raise ValueError("droplet_template_ambiguous_or_missing")
    return candidates.pop()


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    payload = droplet_template(args.binary.read_bytes())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(payload)


if __name__ == "__main__":
    run(main)
