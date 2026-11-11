"""Verify model-list scene rows, saved/live labels, hierarchy and weak services."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import TypedDict, cast
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.project_load.__main__ import Scene, post
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


class Point(TypedDict):
    x: float
    y: float
    z: float


class Bounds(TypedDict):
    min_corner: Point
    max_corner: Point


class Model(TypedDict):
    id: str
    bounding_box: Bounds


class Models(TypedDict):
    models: list[Model]


def fixture(server: str, mode: str, root: Path) -> Path:
    scene = cast(
        Scene,
        post(
            server,
            "scene/create",
            {
                "machine_type": "FORM-4-0" if mode == "labels" else "FS30-1-0",
                "material_code": "FLGPBK05" if mode == "labels" else "FLP12W01",
                "layer_thickness_mm": 0.1 if mode == "labels" else 0.11,
            },
        ),
    )["scene_id"]
    try:
        source = root / "cube.stl"
        mesh(source, 20, "cube")
        post(
            server,
            "scene/model/import",
            {"scene_id": scene, "file": str(source), "name": "Cube λ"},
        )
        if mode == "cage":
            post(
                server,
                "scene/model/cage",
                {
                    "scene_id": scene,
                    "cage_label": "Cage λ",
                    "generate_mesh_label": False,
                },
            )
        if mode == "labels":
            item = cast(Models, post(server, "scene/model/list", {"scene_id": scene}))[
                "models"
            ][0]
            low, high = (
                item["bounding_box"]["min_corner"],
                item["bounding_box"]["max_corner"],
            )
            x, y = (low["x"] + high["x"]) / 2, (low["y"] + high["y"]) / 2
            for text, dx, dy in (("Label λ", 0, 0), ("B", -8, -4)):
                post(
                    server,
                    "scene/model/label",
                    {
                        "scene_id": scene,
                        "model_ids": [item["id"]],
                        "label": text,
                        "font_size_mm": 2,
                        "depth_mm": 0.3,
                        "orientation": {"x": 0.0, "y": 0.0, "z": 0.0},
                        "position": {"x": x + dx, "y": y + dy, "z": high["z"]},
                    },
                )
        project = root / "project.form"
        post(server, "scene/save", {"scene_ids": [scene], "file": str(project)})
        return project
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
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--case", choices=("part", "cage", "labels", "view"))
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-models-list-") as directory:
        for mode in ("part", "cage", "labels", "view"):
            if args.case not in (None, mode):
                continue
            root = Path(directory) / mode
            root.mkdir()
            project = fixture(args.reader_url, mode, root)
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        (Path(__file__).parent / mode / "main.qml").resolve().as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--source-url",
                        project.as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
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
                        + ";qml.debug=false;*.info=false",
                    },
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                "models_list_" + mode,
                silent_stderr=True,
            )
            contracts = json.loads(
                args.resources.resolve().with_name("desktop-contracts.json").read_text()
            )["classes"]
            check_contract(
                contracts["PreForm::UI::ModelsListViewModel"],
                json.loads((root / "model.json").read_text()),
                superclass="PreForm::QtUtils::ShallowTreeViewModel",
            )
            if mode == "labels":
                expected = contracts["PreForm::UI::ModelsListMeshLabelItem"]
                actual = json.loads((root / "label.json").read_text())
                check_contract(expected, actual, superclass="")
                if (
                    actual["size"] != 48
                    or actual["alignment"] != 8
                    or actual["meta_flags"] != expected["flags"]
                ):
                    raise Failure(
                        "label_gadget_layout",
                        size=actual["size"],
                        alignment=actual["alignment"],
                        flags=actual["meta_flags"],
                    )


if __name__ == "__main__":
    run("models_list", main)
