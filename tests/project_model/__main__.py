"""Verify real hierarchical Qt indexes, native row fields and persistent updates."""

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import Literal, cast
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.models_list.__main__ import fixture as model_fixture
from tests.project_load.__main__ import Scene, post
from tests.support import Parser, checked, run
from tests.translation.__main__ import Technology, fixture


def actions_fixture(server: str, root: Path, technology: Technology) -> Path:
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
        source = root / "cube.stl"
        mesh(source, 10, "cube")
        for name in ("Part A", "Part B", "Part C", "Part D"):
            post(
                server,
                "scene/model/import",
                {"scene_id": scene, "file": str(source), "name": name},
            )
        project = root / "actions.form"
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
    parser.add_argument("--editor-fixture-root", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument(
        "--case",
        choices=(
            "sls",
            "sla",
            "cage",
            "edits",
            "actions_sls",
            "actions_sla",
            "moves_sls",
            "moves_sla",
            "open_label",
            "open_hole",
        ),
    )
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    cases: tuple[
        Technology
        | Literal[
            "cage",
            "edits",
            "actions_sls",
            "actions_sla",
            "moves_sls",
            "moves_sla",
            "open_label",
            "open_hole",
        ],
        ...,
    ] = (
        "sls",
        "sla",
        "cage",
        "edits",
        "actions_sls",
        "actions_sla",
        "moves_sls",
        "moves_sla",
        "open_label",
        "open_hole",
    )
    for technology in cases:
        if args.case is not None and args.case != technology:
            continue
        with tempfile.TemporaryDirectory(
            prefix=f"morpfer-project-model-{technology}-"
        ) as directory:
            root = Path(directory)
            if technology in ("actions_sls", "actions_sla", "moves_sls", "moves_sla"):
                source = actions_fixture(
                    args.reader_url,
                    root,
                    "sls" if technology.endswith("sls") else "sla",
                )
                qml_file = (
                    "moves.qml" if technology.startswith("moves_") else "actions.qml"
                )
            elif technology in ("open_label", "open_hole"):
                source = model_fixture(args.reader_url, "labels", root)
                qml_file = "open.qml"
            elif technology == "cage":
                source = model_fixture(args.reader_url, "cage", root)
                qml_file = "main.qml"
            else:
                source = fixture(
                    args.reader_url,
                    root,
                    "sla" if technology == "edits" else technology,
                )[0]
                qml_file = "edits.qml" if technology == "edits" else "main.qml"
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name(qml_file).resolve().as_uri(),
                        "--source-url",
                        source.as_uri(),
                        "--technology",
                        technology,
                        "--saved-url",
                        (root / "replacement.form").as_uri(),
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
                                    str(args.editor_fixture_root.resolve()),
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
                "project_model_" + technology,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("project_model", main)
