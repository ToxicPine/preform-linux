#!/usr/bin/env python3
"""Extract the upstream application bundle from a locked skopeo directory image."""

from __future__ import annotations

import json
import tarfile
from pathlib import Path, PurePosixPath
from typing import TypedDict, cast

from cli import Parser, run


class Layer(TypedDict):
    digest: str


class Manifest(TypedDict):
    layers: list[Layer]


def main() -> None:
    p = Parser(description=__doc__)
    p.add_argument("image", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    manifest = cast(Manifest, json.loads((a.image / "manifest.json").read_text()))
    a.output.mkdir(parents=True, exist_ok=True)
    for layer in manifest["layers"]:
        algorithm, digest = layer["digest"].split(":", 1)
        if algorithm != "sha256":
            raise ValueError("unsupported image digest")
        blob = a.image / digest
        with tarfile.open(blob, "r:*") as archive:
            for member in archive:
                path = PurePosixPath(member.name)
                prefix = PurePosixPath("opt/PreFormServer")
                if not path.is_relative_to(prefix):
                    continue
                relative = path.relative_to(prefix)
                if ".." in relative.parts:
                    raise ValueError("unsafe server bundle path")
                if relative == PurePosixPath("."):
                    continue
                if member.issym() or member.islnk():
                    raise ValueError(
                        f"unexpected link in server application bundle: {relative}"
                    )
                target = a.output / relative
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    stream = archive.extractfile(member)
                    if stream is None:
                        raise ValueError("missing image member")
                    with stream, target.open("wb") as destination:
                        while chunk := stream.read(1024 * 1024):
                            destination.write(chunk)
                    target.chmod(member.mode & 0o755)
                else:
                    raise ValueError(f"unsupported bundle member: {relative}")
    if not (a.output / "PreFormServer").is_file():
        raise ValueError("image has no server executable")


if __name__ == "__main__":
    run(main, input_errors=(tarfile.TarError,))
