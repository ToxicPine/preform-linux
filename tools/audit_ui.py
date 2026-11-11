#!/usr/bin/env python3
"""Inventory recovered QML types; report references requiring native adapters."""

from __future__ import annotations

import json
import re
from collections import Counter
from pathlib import Path
from typing import TypedDict

from cli import Parser, run


class Module(TypedDict):
    directory: str
    qml_types: list[str]
    native_candidates: list[str]
    imports: int


IMPORT = re.compile(r"^import\s+([\w.]+)(?:\s+[\d.]+)?(?:\s+as\s+(\w+))?", re.MULTILINE)
DECL = re.compile(
    r"^(?:singleton\s+)?(\w+)\s+(?:[\d.]+\s+)?([^\s]+\.qml)\s*$", re.MULTILINE
)


def inventory(root: Path) -> dict[str, object]:
    modules: dict[str, Module] = {}
    declared: dict[str, set[str]] = {}
    uses: dict[str, set[str]] = {}
    counts: Counter[str] = Counter()
    for qmldir in sorted(root.rglob("qmldir")):
        text = qmldir.read_text()
        match = re.search(r"^module\s+([\w.]+)", text, re.MULTILINE)
        if match:
            uri = match[1]
            declared.setdefault(uri, set()).update(
                name for name, _ in DECL.findall(text)
            )
            modules[uri] = {
                "directory": str(qmldir.parent.relative_to(root)),
                "qml_types": [],
                "native_candidates": [],
                "imports": 0,
            }
    qml = sorted(root.rglob("*.qml"))
    for path in qml:
        text = path.read_text()
        for uri, alias in IMPORT.findall(text):
            if uri.startswith("Qt"):
                continue
            counts[uri] += 1
            if alias:
                uses.setdefault(uri, set()).update(
                    re.findall(r"\b" + re.escape(alias) + r"\.([A-Z]\w*)", text)
                )
    for uri in sorted(set(modules) | set(counts)):
        module = modules.setdefault(
            uri,
            {"directory": "", "qml_types": [], "native_candidates": [], "imports": 0},
        )
        module["qml_types"] = sorted(declared.get(uri, set()))
        module["native_candidates"] = sorted(
            uses.get(uri, set()) - declared.get(uri, set())
        )
        module["imports"] = counts[uri]
    return {
        "qml_files": len(qml),
        "vendor_modules": len(modules),
        "native_candidate_types": sum(
            len(m["native_candidates"]) for m in modules.values()
        ),
        "method": "Static alias-qualified uppercase references minus qmldir QML declarations; candidates require manual review, not a complete ABI count.",
        "modules": modules,
    }


def main() -> None:
    p = Parser(description=__doc__)
    p.add_argument("resources", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    data = inventory(a.resources)
    a.output.write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    run(main)
