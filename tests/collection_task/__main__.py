"""Verify consent, real FORM uploads, snapshots, native tasks and shutdown."""

import json
import os
import subprocess
import tempfile
import threading
from pathlib import Path
from typing import cast

from tests.collection_upload.__main__ import Server
from tests.http_project.__main__ import post
from tests.model_fit.__main__ import mesh
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


def project(server: str, root: Path, size: int, thickness: float) -> Path:
    source = root / f"cube-{size}.stl"
    mesh(source, size, "cube")
    scene = post(
        server,
        "scene/create",
        {
            "machine_type": "FORM-4-0",
            "material_code": "FLGPBK05",
            "layer_thickness_mm": thickness,
        },
    )["scene_id"]
    try:
        post(server, "scene/model/import", {"scene_id": scene, "file": str(source)})
        target = root / f"cube-{size}.form"
        post(server, "scene/save", {"scene_ids": [scene], "file": str(target)})
        return target
    finally:
        post(server, "scene/delete", {"scene_id": scene}, method="DELETE")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    expected = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]["PreForm::DataCollection::DataCollectionManager"]
    modes = (
        "unknown",
        "declined",
        "accepted",
        "snapshot",
        "save_error",
        "rejected",
        "request_error",
        "upload_error",
        "malformed",
        "cancel_before",
        "cancel_save",
        "cancel_request",
        "cancel_upload",
        "shutdown_request",
        "shutdown_upload",
        "unstarted",
    )
    with tempfile.TemporaryDirectory(prefix="morpfer-collection-task-") as directory:
        root = Path(directory)
        source = project(args.reader_url, root, 3, 0.1)
        second = project(args.reader_url, root, 5, 0.05)
        server = Server(payload=None, progress_root=root)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        command = [str(args.binary.resolve())]
        if args.runner:
            command.insert(0, str(args.runner.resolve()))
        try:
            for mode in modes:
                case = root / mode
                temporary = case / "temporary"
                temporary.mkdir(parents=True)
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
                            "--second-project",
                            second.as_uri(),
                            "--test-root",
                            case.as_uri(),
                            "--mode",
                            mode,
                        ],
                        env=os.environ
                        | {
                            "PREFORM_CRASH_DSN": "",
                            "PREFORM_ENV_COLLECTION_ENDPOINT": f"http://127.0.0.1:{server.server_port}/{mode}/request",
                            "TMPDIR": str(temporary),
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
                        check=False,
                        timeout=180,
                    ),
                    "collection_task_" + mode,
                    silent_stderr=True,
                )
                check_contract(
                    expected, json.loads((case / "contract.json").read_text())
                )
                if list(temporary.glob("morpfer-collection-*")):
                    raise Failure("collection_temporary_files_leaked", mode=mode)
        finally:
            server.shutdown()
            thread.join()
        if server.failures:
            raise Failure("collection_task_fixture_failed", codes=server.failures)
        for mode in ("unknown", "declined", "save_error", "cancel_before", "unstarted"):
            if mode in server.requests:
                raise Failure("collection_unexpected_request", mode=mode)
        for mode in ("accepted", "snapshot"):
            if (
                server.requests.get(mode) != ["request", "upload"]
                or mode not in server.uploaded
            ):
                raise Failure("collection_upload_missing", mode=mode)
            saved = root / f"uploaded-{mode}.form"
            saved.write_bytes(server.uploaded[mode])
            opened = cast(
                list[dict[str, object]],
                post(args.reader_url, "scene/open", {"file": str(saved)})["scenes"],
            )
            try:
                if len(opened) != 1:
                    raise Failure("collection_archive_scene_count")
                models = post(
                    args.reader_url,
                    "scene/model/list",
                    {"scene_id": opened[0]["scene_id"]},
                )["models"]
                if not isinstance(models, list) or len(models) != 1:
                    raise Failure("collection_archive_model_count")
                settings = cast(dict[str, object], opened[0]["scene_settings"])
                if (
                    settings.get("material_code") != "FLGPBK05"
                    or float(cast(str, settings.get("layer_thickness_mm"))) != 0.1
                ):
                    raise Failure(
                        "collection_archive_settings", mode=mode, actual=settings
                    )
                model = cast(dict[str, object], models[0])
                bounds = cast(dict[str, dict[str, float]], model["bounding_box"])
                if any(
                    abs(bounds["max_corner"][axis] - bounds["min_corner"][axis] - 3)
                    > 0.001
                    for axis in ("x", "y", "z")
                ):
                    raise Failure("collection_archive_snapshot_changed")
            finally:
                for scene in opened:
                    post(
                        args.reader_url,
                        "scene/delete",
                        {"scene_id": scene["scene_id"]},
                        method="DELETE",
                    )


if __name__ == "__main__":
    run("collection_task", main)
