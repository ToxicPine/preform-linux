"""Verify native part/cage report data using FORM fixtures from the official server."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import cast
from urllib.request import Request, urlopen

from tests.project_load.__main__ import Scene, post, tetrahedron
from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--reader-url", required=True)
    args = parser.parse_args()
    case = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix="preform-model-statistics-") as directory:
        root = Path(directory)
        scene = cast(
            Scene,
            post(
                args.reader_url,
                "scene/create",
                {
                    "machine_type": "FS30-1-0",
                    "material_code": "FLP12W01",
                    "layer_thickness_mm": 0.11,
                },
            ),
        )["scene_id"]
        try:
            part = root / "part"
            part.mkdir()
            mesh = part / "tetrahedron.stl"
            tetrahedron(mesh)
            post(
                args.reader_url,
                "scene/model/import",
                {"scene_id": scene, "file": str(mesh), "name": "Part λ"},
            )
            for name, qml in (
                ("part", case / "part/main.qml"),
                ("cage", case / "cage/main.qml"),
                ("view", case / "view/main.qml"),
            ):
                assets = root / name
                assets.mkdir(exist_ok=True)
                if name == "cage":
                    post(
                        args.reader_url,
                        "scene/model/cage",
                        {
                            "scene_id": scene,
                            "cage_label": "Cage λ",
                            "generate_mesh_label": False,
                        },
                    )
                fixture = assets / "project.form"
                post(
                    args.reader_url,
                    "scene/save",
                    {"scene_ids": [scene], "file": str(fixture)},
                )
                command = [
                    sys.executable,
                    "-m",
                    "tests.support.qml",
                    "--binary",
                    str(args.binary.resolve()),
                    "--qml",
                    str(qml),
                ]
                if args.runner is not None:
                    command += ["--runner", str(args.runner.resolve())]
                command += [
                    "--",
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--source-url",
                    fixture.as_uri(),
                ]
                checked(
                    subprocess.run(
                        command,
                        capture_output=True,
                        text=True,
                        check=False,
                        timeout=150,
                    ),
                    name,
                )
        finally:
            request = Request(
                args.reader_url.rstrip("/") + "/v1/scene/delete/",
                data=json.dumps({"scene_id": scene}).encode(),
                headers={"Content-Type": "application/json"},
                method="DELETE",
            )
            with urlopen(request, timeout=120):
                pass


if __name__ == "__main__":
    run("model_statistics", main)
