"""Verify native FORM loading, undoable imports, cancellation, and geometry."""

from __future__ import annotations

import json
import math
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import TypedDict, cast
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from tests.support import Failure, Parser, checked
from tests.support import run as run_case
from tests.thumbnails.__main__ import verify_png


class Scene(TypedDict):
    scene_id: str
    scene_settings: dict[str, object]


class Model(TypedDict):
    name: str
    raw_mesh_hash: str
    canonical_model_hash: str


class Models(TypedDict):
    models: list[Model]


class Project(TypedDict):
    scenes: list[Scene]


def post(server: str, path: str, body: dict[str, object]) -> object:
    request = Request(
        server.rstrip("/") + "/v1/" + path + "/",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urlopen(request, timeout=120) as response:
            data = response.read()
            return json.loads(data) if data else None
    except HTTPError as error:
        raise Failure("server_request_failed", route=path, status=error.code) from None
    except URLError as error:
        raise Failure(
            "server_connection_failed",
            route=path,
            type=type(error.reason).__name__,
            errno=error.reason.errno if isinstance(error.reason, OSError) else None,
        ) from None
    except OSError as error:
        raise Failure(
            "server_connection_failed",
            route=path,
            type=type(error).__name__,
            errno=error.errno,
        ) from None


def tetrahedron(path: Path) -> None:
    vertices = ((0.0, 0.0, 0.0), (10.0, 0.0, 0.0), (0.0, 10.0, 0.0), (0.0, 0.0, 10.0))
    faces = ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3))
    data = bytearray(b"Native FORM loading fixture".ljust(80, b"\0"))
    data += struct.pack("<I", len(faces))
    for a, b, c in faces:
        u = tuple(vertices[b][i] - vertices[a][i] for i in range(3))
        v = tuple(vertices[c][i] - vertices[a][i] for i in range(3))
        normal = (
            u[1] * v[2] - u[2] * v[1],
            u[2] * v[0] - u[0] * v[2],
            u[0] * v[1] - u[1] * v[0],
        )
        length = math.sqrt(sum(value * value for value in normal))
        data += struct.pack(
            "<12fH",
            *(value / length for value in normal),
            *vertices[a],
            *vertices[b],
            *vertices[c],
            0,
        )
    path.write_bytes(data)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument(
        "--reader-url", help="Independent upstream server for a real mesh round trip"
    )
    parser.add_argument(
        "--preview",
        type=Path,
        help="Render the restored mesh (requires OpenGL and reader URL)",
    )
    args = parser.parse_args()
    if args.preview is not None and args.reader_url is None:
        parser.error("--preview requires --reader-url")
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    with tempfile.TemporaryDirectory(prefix="preform-load-") as directory:
        root = Path(directory)
        source = root / "project-λ.form"
        subset = root / "subset.form"
        reverse = root / "reverse.form"
        invalid = root / "invalid.form"
        invalid.write_bytes(b"This is not a FORM archive")
        environment = os.environ.copy()
        environment.update(
            XDG_CONFIG_HOME=str(root / "config"),
            XDG_DATA_HOME=str(root / "data"),
            XDG_CACHE_HOME=str(root / "cache"),
            PREFORM_CRASH_DSN="",
        )
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")

        def run(
            fixture: str,
            options: list[str],
            *,
            profile: Path | None = None,
            silent_stderr: bool = False,
        ) -> str:
            fixture_environment = environment
            if profile is not None:
                fixture_environment = environment | {
                    "XDG_CONFIG_HOME": str(profile / "config"),
                    "XDG_DATA_HOME": str(profile / "data"),
                    "XDG_CACHE_HOME": str(profile / "cache"),
                }
            completed = subprocess.run(
                [
                    *command,
                    "--qml",
                    (
                        Path(__file__).resolve().parents[1] / fixture / "main.qml"
                    ).as_uri(),
                    *options,
                ],
                env=fixture_environment,
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            )
            return checked(completed, fixture, silent_stderr=silent_stderr)

        options = [
            "--source-url",
            source.as_uri(),
            "--subset-url",
            subset.as_uri(),
            "--reverse-url",
            reverse.as_uri(),
            "--invalid-url",
            invalid.as_uri(),
            "--missing-url",
            (root / "missing.form").as_uri(),
        ]
        run("callback_tasks", [])
        run("qml_lifecycle", [])
        run("material_catalog", [])
        run("job_setup_material_version", [])
        run("job_setup_material_sources", [], silent_stderr=True)
        run("job_setup_material_catalog", [], silent_stderr=True)
        run("material_cost_editor", [])
        run("scoped_logger", [])
        model_arguments = [
            "--binary",
            str(args.binary.resolve()),
            "--resources",
            str(args.resources.resolve()),
            "--vendor-library",
            str(args.vendor_library.resolve()),
        ]
        if args.runner is not None:
            model_arguments += ["--runner", str(args.runner.resolve())]

        def model_cases(module: str, target: Path | None = None) -> None:
            checked(
                subprocess.run(
                    [
                        sys.executable,
                        "-m",
                        "tests." + module,
                        *model_arguments,
                        *([] if target is None else ["--target-form", target.as_uri()]),
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=900,
                ),
                module,
            )

        model_cases("job_setup_native")
        model_cases("model_loader")
        model_cases("model_resume")
        model_cases("model_sizes")
        model_cases("model_fit")
        model_cases("import_stl_state")
        model_cases("import_stl_ui")
        model_cases("firmware_download")
        model_cases("print_setting_catalog")
        run("voxel_cache", [])
        run("printer_models", [])
        run("project_import_errors", options)
        embedded = root / "embedded-custom.form"
        embedded_output = run(
            "embedded_profiles",
            ["--produce", "--source-url", embedded.as_uri()],
        )
        embedded_manifest: dict[str, object] | None = None
        for line in embedded_output.splitlines():
            if line.startswith("info: {"):
                event = json.loads(line.removeprefix("info: "))
                if event.get("event") == "embedded-profile-fixture":
                    embedded_manifest = event
        if embedded_manifest is None:
            raise Failure("embedded_profile_manifest_missing")
        run(
            "embedded_profiles",
            [
                "--source-url",
                embedded.as_uri(),
                "--profile-id",
                str(embedded_manifest["id"]),
                "--profile-name",
                str(embedded_manifest["name"]),
                "--profile-version",
                str(embedded_manifest["version"]),
            ],
        )
        run(
            "embedded_profile_resolution",
            [
                "--source-url",
                embedded.as_uri(),
                "--save-url",
                (root / "embedded-resolved.form").as_uri(),
            ],
        )
        run(
            "project_import_preferences",
            ["--source-url", embedded.as_uri()],
            profile=root / "import-preferences",
        )
        controller_command = [
            sys.executable,
            "-m",
            "tests.load_controller_profiles",
            "--binary",
            str(args.binary.resolve()),
            "--resources",
            str(args.resources.resolve()),
            "--vendor-library",
            str(args.vendor_library.resolve()),
            "--source-url",
            embedded.as_uri(),
        ]
        if args.runner is not None:
            controller_command += ["--runner", str(args.runner.resolve())]
        for choice in ("missing", "library", "file", "copy", "cancel"):
            checked(
                subprocess.run(
                    [*controller_command, "--choice", choice],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=240,
                    check=False,
                ),
                f"controller_profiles_{choice}",
            )
        produced = run("project_load", [*options, "--produce"])
        profiles: object = None
        for line in produced.splitlines():
            if line.startswith("info: {"):
                event = json.loads(line.removeprefix("info: "))
                if event.get("event") == "form-fixture":
                    profiles = event["profiles"]
        if profiles is None or not source.is_file() or source.stat().st_size == 0:
            raise Failure("form_fixture_missing", profiles=profiles, file=str(source))
        run("project_load", [*options, "--expected-profiles", json.dumps(profiles)])
        volumes = [
            {"name": name, "profile": profile}
            for name, profile in zip(
                ("Primary λ", "Secondary β"),
                cast(list[dict[str, object]], profiles),
                strict=True,
            )
        ]
        imported = root / "imported.form"
        run(
            "project_import",
            [
                "--source-url",
                source.as_uri(),
                "--expected-volumes",
                "2",
                "--expected-models",
                "0",
                "--save-url",
                imported.as_uri(),
            ],
        )
        for saved, selection, active in (
            # The upstream project loader leaves desktop selection unset;
            # application selects the first volume in the saved ordering.
            (source, volumes, 0),
            (subset, [volumes[0]], 0),
            (reverse, list(reversed(volumes)), 0),
            (imported, volumes, 0),
        ):
            run(
                "project_selection",
                [
                    "--source-url",
                    saved.as_uri(),
                    "--expected-volumes",
                    json.dumps(selection),
                    "--expected-active",
                    str(active),
                ],
            )
        if args.reader_url is not None:
            reader: str = args.reader_url
            mesh = root / "tetrahedron-λ.stl"
            tetrahedron(mesh)
            scene = cast(
                Scene,
                post(
                    reader,
                    "scene/create",
                    {
                        "machine_type": "FORM-4-0",
                        "material_code": "FLGPBK05",
                        "print_setting": "DEFAULT",
                        "layer_thickness_mm": 0.025,
                    },
                ),
            )
            post(
                reader,
                "scene/model/import",
                {
                    "scene_id": scene["scene_id"],
                    "file": str(mesh),
                    "name": "Native tetrahedron λ",
                    "units": "MILLIMETERS",
                },
            )
            original = cast(
                Models,
                post(reader, "scene/model/list", {"scene_id": scene["scene_id"]}),
            )["models"]
            mesh_project = root / "mesh-λ.form"
            post(
                reader,
                "scene/save",
                {
                    "file": str(mesh_project),
                    "scene_ids": [scene["scene_id"]],
                    "project_name": "Native mesh λ",
                },
            )
            roundtrip = root / "mesh-roundtrip.form"
            model_source = root / "multi-volume-models.form"
            model_target = root / "imported-models.form"
            run(
                "project_import_models",
                [
                    "--produce",
                    "--source-url",
                    mesh_project.as_uri(),
                    "--save-url",
                    model_source.as_uri(),
                ],
            )
            run(
                "project_import_models",
                [
                    "--source-url",
                    model_source.as_uri(),
                    "--save-url",
                    model_target.as_uri(),
                ],
            )
            model_scenes = cast(
                Project, post(reader, "scene/open", {"file": str(model_target)})
            )["scenes"]
            if len(model_scenes) != 2:
                raise Failure("models_import_volume_count", count=len(model_scenes))
            for index, imported_scene in enumerate(model_scenes):
                models = cast(
                    Models,
                    post(
                        reader,
                        "scene/model/list",
                        {"scene_id": imported_scene["scene_id"]},
                    ),
                )["models"]
                if len(models) != (0 if index == 0 else 4) or any(
                    model["raw_mesh_hash"] != original[0]["raw_mesh_hash"]
                    for model in models
                ):
                    raise Failure("models_import_geometry", volume=index, models=models)
            imported_mesh = root / "mesh-imported.form"
            run(
                "project_import",
                [
                    "--source-url",
                    mesh_project.as_uri(),
                    "--expected-volumes",
                    "1",
                    "--expected-models",
                    "1",
                    "--save-url",
                    imported_mesh.as_uri(),
                ],
            )
            geometry_options = [
                "--source-url",
                imported_mesh.as_uri(),
                "--roundtrip-url",
                roundtrip.as_uri(),
            ]
            if args.preview is not None:
                geometry_options += ["--preview-url", args.preview.resolve().as_uri()]
            run("project_load_geometry", geometry_options)
            if args.preview is not None:
                verify_png(args.preview)
                run("job_setup_material_card", [])
                run("job_setup_material_assets", [], silent_stderr=True)
                run("job_setup_material_group", [])
                model_cases("job_setup_factory")
                model_cases("native_camera")
                model_cases("job_setup_device_info_data")
                model_cases("job_setup_controller")
                model_cases("job_setup_core_device_info")
                model_cases("job_setup_empty_device_info")
                model_cases("job_setup_fleet_data")
                model_cases("job_setup_fleet_categories")
                model_cases("job_setup_section")
                model_cases("job_setup_state")
                model_cases("job_setup_material_selection")
                model_cases("job_setup_material_step")
                model_cases("job_setup_printer_types")
                model_cases("job_setup_printer_step")
                model_cases("add_printer")
                model_cases("job_setup_choices")
                model_cases("job_setup_step")
                model_cases("job_setup_print_settings")
                model_cases("job_setup_print_options")
                model_cases("job_setup_print_step")
            opened = cast(
                Project, post(reader, "scene/open", {"file": str(roundtrip)})
            )["scenes"]
            if (
                len(opened) != 1
                or opened[0]["scene_settings"] != scene["scene_settings"]
            ):
                raise Failure("geometry_settings_changed", scene_count=len(opened))
            restored = cast(
                Models,
                post(reader, "scene/model/list", {"scene_id": opened[0]["scene_id"]}),
            )["models"]
            if (
                len(original) != 1
                or len(restored) != 1
                or any(
                    original[0][key] != restored[0][key]
                    for key in ("name", "raw_mesh_hash", "canonical_model_hash")
                )
            ):
                raise Failure(
                    "geometry_models_changed", original=original, restored=restored
                )
            post(
                reader,
                "scene/model/auto-support",
                {"scene_id": opened[0]["scene_id"], "height_above_raft_mm": 5},
            )
            supported = root / "supported.form"
            post(
                reader,
                "scene/save",
                {
                    "file": str(supported),
                    "scene_ids": [opened[0]["scene_id"]],
                    "project_name": "Support preservation",
                },
            )
            run("support_preservation", ["--source-url", supported.as_uri()])
            run("material_cost", ["--source-url", supported.as_uri()])
            run("sls_material_usage", ["--source-url", supported.as_uri()])
            run("job_statistics", ["--source-url", supported.as_uri()])
            checked(
                subprocess.run(
                    [
                        sys.executable,
                        "-m",
                        "tests.model_statistics",
                        *model_arguments,
                        "--reader-url",
                        reader,
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=360,
                ),
                "model_statistics",
            )
            checked(
                subprocess.run(
                    [
                        sys.executable,
                        "-m",
                        "tests.support_factory",
                        *model_arguments,
                        "--source-url",
                        supported.as_uri(),
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=1200,
                ),
                "support_factory",
            )
            run(
                "model_loader",
                ["--source-url", mesh.as_uri(), "--target-form", supported.as_uri()],
            )
            model_cases("model_resume", supported)
            model_cases("model_sizes", supported)
            model_cases("model_fit", supported)
            model_cases("import_stl_state", supported)
            model_cases("import_stl_ui", supported)
            model_cases("place_supports", supported)
            legacy_command = [
                sys.executable,
                "-m",
                "tests.import_form_state",
                "--binary",
                str(args.binary.resolve()),
                "--resources",
                str(args.resources.resolve()),
                "--vendor-library",
                str(args.vendor_library.resolve()),
                "--source-url",
                supported.as_uri(),
            ]
            if args.runner is not None:
                legacy_command += ["--runner", str(args.runner.resolve())]
            checked(
                subprocess.run(
                    legacy_command,
                    env=environment,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=1200,
                ),
                "import_form_state",
            )
            run("merged_models", ["--source-url", supported.as_uri()])
            run("prepared_supports", ["--source-url", supported.as_uri()])
            run("prepared_supports", ["--source-url", supported.as_uri(), "--retarget"])
            for controller_options in (
                [],
                ["--cancel"],
                ["--models-only"],
                ["--models-only", "--preserve"],
                ["--models-only", "--cancel-supports"],
            ):
                run(
                    "load_controller",
                    ["--source-url", supported.as_uri(), *controller_options],
                )


if __name__ == "__main__":
    run_case("project_load", main)
