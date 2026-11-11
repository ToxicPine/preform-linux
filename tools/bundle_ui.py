#!/usr/bin/env python3
"""Bundle recovered resources and adapters without rewriting upstream QML."""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from pathlib import Path

from cli import Parser, run

DROP = (
    "plugin ",
    "optional plugin ",
    "classname ",
    "linktarget ",
    "typeinfo ",
    "depends ",
)


def declaration(line: str) -> tuple[str, str] | None:
    match = re.fullmatch(
        r"(?:singleton\s+|internal\s+)?(\w+)\s+(\d+\.\d+)\s+\S+\.qml", line.strip()
    )
    return (match[1], match[2]) if match else None


def bundle(resources: Path, adapters: Path, qrc: Path) -> None:
    generated = qrc.resolve().parent / "generated-imports"
    generated.mkdir(parents=True, exist_ok=True)
    aliases = {
        source.relative_to(resources).as_posix(): source.resolve()
        for source in sorted(resources.rglob("*"))
        if source.is_file() and source.name != "manifest.json"
    }
    module_roots: dict[str, str] = {}
    for qmldir in sorted(resources.rglob("qmldir")):
        content = qmldir.read_text()
        module = re.search(r"^module\s+([\w.]+)", content, re.MULTILINE)
        if module is None:
            continue
        relative = qmldir.parent.relative_to(resources).as_posix()
        lines = [line for line in content.splitlines() if not line.startswith(DROP)]
        if not any(line.startswith("prefer ") for line in lines):
            lines.append(f"prefer :/{relative}/")
        module_path = module[1].replace(".", "/")
        preferred = next(
            line.removeprefix("prefer :/").rstrip("/")
            for line in lines
            if line.startswith("prefer :/")
        )
        module_roots[module_path] = preferred
        mapped = generated / module_path / "qmldir"
        mapped.parent.mkdir(parents=True, exist_ok=True)
        mapped.write_text("\n".join(lines) + "\n")
        aliases[f"modules/{module_path}/qmldir"] = mapped
        aliases[qmldir.relative_to(resources).as_posix()] = mapped
        # qmldir's `prefer` directive redirects QML types, but JavaScript imports
        # are still resolved relative to the module directory.
        for source in qmldir.parent.rglob("*.js"):
            suffix = source.relative_to(qmldir.parent).as_posix()
            aliases[f"modules/{module_path}/{suffix}"] = source.resolve()
    adapter_roots: dict[Path, str] = {}
    for qmldir in sorted(adapters.rglob("qmldir")):
        module_path = qmldir.parent.relative_to(adapters).as_posix()
        adapter_roots[qmldir.parent] = module_path
        alias = f"modules/{module_path}/qmldir"
        if alias not in aliases:
            aliases[alias] = qmldir.resolve()
            continue
        # An adapter extends its upstream module. Preserve upstream QML types,
        # and replace only declarations explicitly supplied by the adapter.
        additions = qmldir.read_text().splitlines()
        replaced = {key for line in additions if (key := declaration(line))}
        mapped = aliases[alias]
        original = [
            line
            for line in mapped.read_text().splitlines()
            if declaration(line) not in replaced
        ]
        original.extend(
            line for line in additions if not line.startswith(("module ", "prefer "))
        )
        mapped.write_text("\n".join(original) + "\n")
    for source in sorted(adapters.rglob("*")):
        if not source.is_file() or source.name == "qmldir":
            continue
        aliases["modules/" + source.relative_to(adapters).as_posix()] = source.resolve()
        owner = next(
            (parent for parent in source.parents if parent in adapter_roots), None
        )
        if owner is not None and (prefix := module_roots.get(adapter_roots[owner])):
            # QML follows qmldir's upstream `prefer` prefix for adapter types too.
            aliases[prefix + "/" + source.relative_to(owner).as_posix()] = (
                source.resolve()
            )
    root = ET.Element("RCC")
    group = ET.SubElement(root, "qresource", prefix="/")
    for alias, source in sorted(aliases.items()):
        ET.SubElement(group, "file", alias=alias).text = str(source)
    ET.indent(root)
    ET.ElementTree(root).write(qrc, encoding="utf-8", xml_declaration=True)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("resources", type=Path)
    parser.add_argument("qrc", type=Path)
    parser.add_argument("--adapters", type=Path, required=True)
    args = parser.parse_args()
    bundle(args.resources, args.adapters, args.qrc)


if __name__ == "__main__":
    run(main)
