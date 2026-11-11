"""Verify layout defaults, original controls, SDK packing, and scene history."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import cast
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.project_load.__main__ import Scene, post
from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract


def fixture(server: str, root: Path, technology: str) -> Path:
    sls = technology == "sls"
    scene = cast(
        Scene,
        post(
            server,
            "scene/create",
            {
                "machine_type": "FS30-1-0" if sls else "FORM-4-0",
                "material_code": "FLP12W01" if sls else "FLGPBK05",
                "layer_thickness_mm": 0.11 if sls else 0.1,
            },
        ),
    )["scene_id"]
    try:
        source = root / "cube.stl"
        mesh(source, 20, "cube")
        for index in range(3):
            post(
                server,
                "scene/model/import",
                {"scene_id": scene, "file": str(source), "name": f"Cube {index}"},
            )
        target = root / "project.form"
        post(server, "scene/save", {"scene_ids": [scene], "file": str(target)})
        return target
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
    expected = json.loads(
        args.resources.resolve().with_name("desktop-contracts.json").read_text()
    )["classes"]
    for technology in ("sla", "sls"):
        with tempfile.TemporaryDirectory(
            prefix="morpfer-layout-" + technology + "-"
        ) as directory:
            root = Path(directory)
            source = fixture(args.reader_url, root, technology)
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
                        "--test-root",
                        root.as_uri() + "/",
                        "--source-url",
                        source.as_uri(),
                        "--technology",
                        technology,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                        "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                        + ";qml.info=false;*.info=false",
                        "QML_IMPORT_PATH": os.pathsep.join(
                            filter(
                                None,
                                (
                                    str(args.fixture_root.resolve()),
                                    os.environ.get("QML_IMPORT_PATH"),
                                ),
                            )
                        ),
                    },
                    capture_output=True,
                    text=True,
                    timeout=240,
                    check=False,
                ),
                "auto_layout_" + technology,
                silent_stderr=True,
            )
            for file, name in [
                ("options", "PreForm::LibPreForm::AutoLayoutOptions"),
                ("tracker", "PreForm::LibPreForm::AutoLayoutOptionsTracker"),
                ("factory", "PreForm::AutoLayout::AutoLayoutTaskFactory"),
            ]:
                check_contract(
                    expected[name], json.loads((root / (file + ".json")).read_text())
                )


if __name__ == "__main__":
    run("auto_layout", main)
