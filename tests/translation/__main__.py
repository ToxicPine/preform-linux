"""Verify native translation geometry, ownership, history and original controls."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import Literal, TypedDict, cast
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.models_list.__main__ import Model
from tests.project_load.__main__ import Scene, post
from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract

type Technology = Literal["sls", "sla"]


class NamedModel(Model):
    name: str


class Models(TypedDict):
    models: list[NamedModel]


def fixture(
    server: str, root: Path, technology: Technology = "sls"
) -> tuple[Path, list[float]]:
    scene = cast(
        Scene,
        post(
            server,
            "scene/create",
            {
                "machine_type": "FS30-1-0" if technology == "sls" else "FORM-4-0",
                "material_code": "FLP12W01" if technology == "sls" else "FLGPBK05",
                "layer_thickness_mm": 0.11 if technology == "sls" else 0.1,
            },
        ),
    )["scene_id"]
    try:
        for size, x in ((20, -40), (10, 60)):
            source = root / f"cube-{size}.stl"
            mesh(source, size, "cube")
            post(
                server,
                "scene/model/import",
                {"scene_id": scene, "file": str(source), "name": f"Cube {size}"},
            )
            models = cast(
                Models, post(server, "scene/model/list", {"scene_id": scene})
            )["models"]
            current = [item for item in models if item["name"] == f"Cube {size}"]
            post(
                server,
                "scene/model/translate",
                {
                    "scene_id": scene,
                    "model_ids": [current[0]["id"]],
                    "mode": "ABSOLUTE",
                    "position": {"x": x, "y": 20, "z": 30},
                },
            )
        models = cast(Models, post(server, "scene/model/list", {"scene_id": scene}))[
            "models"
        ]
        center = [
            sum(
                (
                    item["bounding_box"]["min_corner"][axis]
                    + item["bounding_box"]["max_corner"][axis]
                )
                / 2
                for item in models
            )
            / len(models)
            for axis in ("x", "y", "z")
        ]
        source = root / "project.form"
        post(server, "scene/save", {"scene_ids": [scene], "file": str(source)})
        return source, center
    finally:
        request = Request(
            server.rstrip("/") + "/v1/scene/delete/",
            data=json.dumps({"scene_id": scene}).encode(),
            headers={"Content-Type": "application/json"},
            method="DELETE",
        )
        with urlopen(request, timeout=120):
            pass


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    cases: tuple[Technology, ...] = ("sls", "sla")
    for technology in cases:
        with tempfile.TemporaryDirectory(
            prefix=f"morpfer-translation-{technology}-"
        ) as directory:
            root = Path(directory)
            source, center = fixture(args.reader_url, root, technology)
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name("main.qml").resolve().as_uri(),
                        "--technology",
                        technology,
                        "--source-url",
                        source.as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
                        "--expected-center",
                        json.dumps(center),
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                        "QML_IMPORT_PATH": os.pathsep.join(
                            filter(
                                None,
                                (
                                    str(args.fixture_root.resolve()),
                                    os.environ.get("QML_IMPORT_PATH"),
                                ),
                            )
                        ),
                        "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                        + ";qml.info=false;*.info=false",
                    },
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                "translation",
                silent_stderr=True,
            )
            contracts = json.loads(
                args.resources.with_name("desktop-contracts.json").read_text()
            )["classes"]
            check_contract(
                contracts["PreForm::Core::FlyoutTranslateController"],
                json.loads((root / "controller.json").read_text()),
            )


if __name__ == "__main__":
    run("translation", main)
