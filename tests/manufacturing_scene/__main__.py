"""Verify real SDK scene payloads and ownership across project replacements."""

import os
import subprocess
import tempfile
from pathlib import Path

from tests.http_project.__main__ import post
from tests.model_fit.__main__ import mesh
from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(
        prefix="morpfer-manufacturing-scene-"
    ) as directory:
        root = Path(directory)
        projects: list[Path] = []
        for size in (5, 3):
            source = root / f"quoted-λ-{size}.stl"
            target = root / f"quoted-{size}.form"
            mesh(source, size, "cube")
            scene = post(
                args.reader_url,
                "scene/create",
                {
                    "machine_type": "FORM-4-0",
                    "material_code": "FLGPBK05",
                    "layer_thickness_mm": 0.1 if size == 5 else 0.05,
                },
            )["scene_id"]
            try:
                post(
                    args.reader_url,
                    "scene/model/import",
                    {"scene_id": scene, "file": str(source)},
                )
                post(
                    args.reader_url,
                    "scene/save",
                    {"scene_ids": [scene], "file": str(target)},
                )
            finally:
                post(
                    args.reader_url,
                    "scene/delete",
                    {"scene_id": scene},
                    method="DELETE",
                )
            projects.append(target)
        command = [str(args.binary.resolve())]
        if args.runner is not None:
            command.insert(0, str(args.runner.resolve()))
        checked(
            subprocess.run(
                [
                    *command,
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--first-project",
                    projects[0].as_uri(),
                    "--second-project",
                    projects[1].as_uri(),
                    "--saved-project",
                    (root / "saved-snapshot.form").as_uri(),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                    "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                    + ";qml.info=false;qml.debug=false",
                },
                capture_output=True,
                text=True,
                timeout=240,
                check=False,
            ),
            "manufacturing_scene",
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("manufacturing_scene", main)
