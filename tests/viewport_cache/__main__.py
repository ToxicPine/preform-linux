"""Verify desktop analysis, manual edits, cache invalidation and laser rendering."""

from __future__ import annotations

import json
import os
import struct
import subprocess
import tempfile
from pathlib import Path
from typing import cast
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.project_load.__main__ import Scene, post
from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract
from tests.support_tracker.__main__ import supported_fixture
from tests.thumbnails.__main__ import verify_png


def analysis_fixtures(server: str, root: Path) -> tuple[Path, Path]:
    cube = root / "cube.stl"
    mesh(cube, 20, "cube")
    data = cube.read_bytes()
    count = struct.unpack_from("<I", data, 80)[0]
    triangles = [struct.unpack_from("<12fH", data, 84 + 50 * i) for i in range(count)]
    scenes: list[Path] = []
    for name in ("unsupported", "seamline"):
        directory = root / name
        directory.mkdir()
        source = directory / (name + ".stl")
        geometry = bytearray(80) + struct.pack(
            "<I", count * (2 if name == "unsupported" else 1)
        )
        for offset in (
            ((0, 0, 0), (40, 0, 40)) if name == "unsupported" else ((0, 0, 0),)
        ):
            for triangle in triangles:
                vertices = [
                    triangle[3 + i] + offset[i % 3]
                    if name == "unsupported"
                    else triangle[3 + i] * (8 if i % 3 == 1 else 1)
                    for i in range(9)
                ]
                geometry.extend(
                    struct.pack("<12fH", *triangle[:3], *vertices, triangle[12])
                )
        source.write_bytes(geometry)
        identifier = cast(
            Scene,
            post(
                server,
                "scene/create",
                {
                    "machine_type": "FORM-4-0",
                    "material_code": "FLGPBK05",
                    "layer_thickness_mm": 0.1,
                },
            ),
        )["scene_id"]
        try:
            post(
                server,
                "scene/model/import",
                {"scene_id": identifier, "file": str(source), "name": name},
            )
            destination = directory / "project.form"
            post(
                server,
                "scene/save",
                {"scene_ids": [identifier], "file": str(destination)},
            )
            scenes.append(destination)
        finally:
            request = Request(
                server.rstrip("/") + "/v1/scene/delete/",
                data=json.dumps({"scene_id": identifier}).encode(),
                headers={"Content-Type": "application/json"},
                method="DELETE",
            )
            with urlopen(request, timeout=120):
                pass
    return scenes[0], scenes[1]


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
    with tempfile.TemporaryDirectory(prefix="morpfer-viewport-cache-") as directory:
        root = Path(directory)
        supported = root / "supported"
        supported.mkdir()
        source = supported_fixture(args.reader_url, supported)
        unsupported, laser = analysis_fixtures(args.reader_url, root)
        for name, qml, fixture, extra in (
            ("supported", "main", source, []),
            ("unsupported", "unsupported", unsupported, []),
            ("manual", "manual", source, []),
            ("manual_overlap", "manual", source, ["--overlap-updates"]),
            ("seamline", "seamline", laser, []),
        ):
            case_root = root / name
            case_root.mkdir(exist_ok=True)
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name(qml + ".qml").resolve().as_uri(),
                        "--test-root",
                        case_root.as_uri() + "/",
                        "--source-url",
                        fixture.as_uri(),
                        *extra,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(case_root / "config"),
                        "XDG_DATA_HOME": str(case_root / "data"),
                        "XDG_CACHE_HOME": str(case_root / "cache"),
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
                "viewport_cache_" + name,
                silent_stderr=True,
            )
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for file, name in (
            ("support", "PreForm::Neediness::SupportPrintabilityCache"),
            ("seamline", "PreForm::Neediness::SeamlineCache"),
            ("minima", "PreForm::Printability::MinimaCache"),
            ("neediness", "PreForm::Neediness::NeedinessCache"),
            ("controller", "PreForm::LibPreForm::CacheUpdateController"),
        ):
            check_contract(
                expected[name], json.loads((supported / (file + ".json")).read_text())
            )
        verify_png(supported / "supported.png")
        verify_png(supported / "empty.png")


if __name__ == "__main__":
    run("viewport_cache", main)
