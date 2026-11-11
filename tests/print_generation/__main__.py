"""Verify real Form 4 generation, preview output and native cancellation."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import cast

from tests.http_project.__main__ import post
from tests.model_fit.__main__ import mesh
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract
from tests.thumbnails.__main__ import verify_png


def project(server: str, root: Path) -> Path:
    source = root / "cube.stl"
    mesh(source, 3, "cube")
    scene = cast(
        str,
        post(
            server,
            "scene/create",
            {
                "machine_type": "FORM-4-0",
                "material_code": "FLGPBK05",
                "layer_thickness_mm": 0.1,
            },
        )["scene_id"],
    )
    try:
        post(server, "scene/model/import", {"scene_id": scene, "file": str(source)})
        path = root / "cube.form"
        post(server, "scene/save", {"scene_ids": [scene], "file": str(path)})
        return path
    finally:
        post(server, "scene/delete", {"scene_id": scene}, method="DELETE")


def verify_output(root: Path) -> None:
    output = root / "output"
    layers = sorted(output.glob("[0-9]*.flfc"))
    if [path.name for path in layers] != [f"{index:08d}.flfc" for index in range(30)]:
        raise Failure("generated_layer_sequence")
    # FLFC payloads are encrypted blocks; their IVs vary across runs. Inspect
    # framing and variation rather than comparing ciphertext against a fixture.
    chunks = [*layers, output / "misc.flfc", output / "printSetting.flfc"]
    if any(path.stat().st_size < 32 or path.stat().st_size % 16 for path in chunks):
        raise Failure("generated_chunk_framing")
    if layers[0].read_bytes() == layers[-1].read_bytes():
        raise Failure("generated_layers_identical")
    settings = list(output.glob("*.fps"))
    if len(settings) != 1:
        raise Failure("generated_setting_count", count=len(settings))
    identifier = json.loads(settings[0].read_text())["metadata"][
        "base_material_identifier"
    ]
    if identifier != {
        "machine_type_id": "FORM-4-0",
        "versioned_material_code": "FLGPBK05",
        "layer_thickness_mm": 0.1,
        "required_capabilities": [],
    }:
        raise Failure("generated_setting_identifier")
    verify_png(output / "preview.png")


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
    contracts = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]
    expected = contracts["PreForm::Form4::Tasks::Form4TaskFactory"]
    parent = next(
        entry["class"]
        for entry in contracts.values()
        if entry["address"] == expected["super_address"]
    )
    with tempfile.TemporaryDirectory(prefix="morpfer-print-generation-") as directory:
        root = Path(directory)
        source = project(args.reader_url, root)
        for mode in ("complete", "cancel_before", "cancel_progress"):
            case = root / mode
            case.mkdir()
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name("main.qml").as_uri(),
                        "--project",
                        source.as_uri(),
                        "--test-root",
                        case.as_uri(),
                        "--mode",
                        mode,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(case / "config"),
                        "XDG_DATA_HOME": str(case / "data"),
                        "XDG_CACHE_HOME": str(case / "cache"),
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
                    timeout=180,
                    check=False,
                ),
                "print_generation_" + mode,
                silent_stderr=True,
            )
            record = json.loads((case / "result.json").read_text())
            check_contract(expected, record["factory"], superclass=parent)
            if not record["virtual_printer"] or record["frames"] <= 0:
                raise Failure("native_fixture_contract")
            if mode == "complete":
                verify_output(case)
            elif mode == "cancel_before" and (case / "output" / "preview.png").exists():
                raise Failure("canceled_task_published_preview")


if __name__ == "__main__":
    run("print_generation", main)
