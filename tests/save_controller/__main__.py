"""Verify the native save scheduler, owning snapshots and desktop save contract."""

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import cast

from tests.collection_task.__main__ import project
from tests.http_project.__main__ import post
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract

MODES = (
    "complete",
    "no_preview",
    "autosave",
    "subset",
    "reordered",
    "filtered",
    "snapshot",
    "default",
    "three",
    "failure",
    "unstarted",
    "cancel_before",
    "cancel_render",
    "cancel_queued",
    "cancel_after_render",
    "cancel_write",
    "destroy_controller",
    "destroy_scheduler",
    "shutdown_render",
    "shutdown_write",
    "original",
    "original_autosave",
    "native_late_cancel",
)
ALIASES = {
    name: "PreForm::" + name
    for name in (
        "ProjectInfoProvider*",
        "PrintSettings::PrintSettingsRegistry*",
        "PrintSettings::I_PrintSettingsApi*",
        "CoreRendering::RenderTaskScheduler*",
        "PreFormPluginManager::PluginManager*",
    )
} | {"ProjectModifiedTracker*": "PreForm::LibPreForm::ProjectModifiedTracker*"}


def verify_saved(reader: str, path: Path, mode: str) -> None:
    opened = post(reader, "scene/open", {"file": str(path)})
    scenes = cast(list[dict[str, object]], opened["scenes"])
    try:
        expected = (
            ["Secondary β"]
            if mode in ("subset", "filtered")
            else (
                ["Secondary β", "Primary edited"]
                if mode == "reordered"
                else ["Primary edited", "Secondary β"]
            )
        )
        if [scene["scene_name"] for scene in scenes] != expected:
            raise Failure("saved_volume_order", mode=mode)
        if opened["project_name"] != (
            "Live project λ"
            if mode in ("autosave", "original_autosave", "native_late_cancel")
            else path.stem
        ):
            raise Failure("saved_project_name", mode=mode)
        for scene in scenes:
            settings = cast(dict[str, object], scene["scene_settings"])
            if (
                settings["material_code"] != "FLGPBK05"
                or float(cast(str, settings["layer_thickness_mm"])) != 0.1
            ):
                raise Failure("saved_snapshot_settings", mode=mode)
            models = cast(
                list[dict[str, object]],
                post(reader, "scene/model/list", {"scene_id": scene["scene_id"]})[
                    "models"
                ],
            )
            if len(models) != 1:
                raise Failure("saved_snapshot_models", mode=mode)
            box = cast(dict[str, dict[str, float]], models[0]["bounding_box"])
            if any(
                abs(box["max_corner"][axis] - box["min_corner"][axis] - 3) > 0.001
                for axis in ("x", "y", "z")
            ):
                raise Failure("saved_snapshot_geometry", mode=mode)
    finally:
        for scene in scenes:
            post(
                reader, "scene/delete", {"scene_id": scene["scene_id"]}, method="DELETE"
            )


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--mode", choices=MODES, action="append")
    args = parser.parse_args()
    expected = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]["PreForm::LibPreForm::SaveFormFileController"]
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-save-controller-") as directory:
        root = Path(directory)
        source = project(args.reader_url, root, 3, 0.1)
        second = project(args.reader_url, root, 5, 0.05)
        for mode in args.mode or MODES:
            case = root / mode
            case.mkdir()
            target = case / ("missing" if mode == "failure" else "") / "saved.form"
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        (
                            Path(__file__).parent
                            / (
                                "reference/main.qml"
                                if mode == "native_late_cancel"
                                else "original/main.qml"
                                if mode.startswith("original")
                                or mode == "native_late_cancel"
                                else "main.qml"
                            )
                        ).as_uri(),
                        "--project",
                        source.as_uri(),
                        "--second-project",
                        second.as_uri(),
                        "--test-root",
                        case.as_uri(),
                        "--destination",
                        target.as_uri(),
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
                    check=False,
                    timeout=180,
                ),
                "save_controller_" + mode,
                silent_stderr=True,
            )
            if mode != "native_late_cancel":
                contract = json.loads((case / "contract.json").read_text())
                check_contract(expected, contract, type_aliases=ALIASES)
                if contract["argument_names"] != [
                    entry["argument_names"] for entry in expected["methods"]
                ]:
                    raise Failure("save_argument_names", mode=mode)
            record = json.loads((case / "result.json").read_text())
            if record["frames"] <= 0:
                raise Failure("save_renderer_not_ready", mode=mode)
            absent = (
                mode.startswith("cancel_") and mode != "cancel_write"
            ) or mode in (
                "unstarted",
                "failure",
                "destroy_scheduler",
                "shutdown_render",
            )
            if absent and target.exists():
                raise Failure("unexpected_saved_file", mode=mode)
            # Cancellation can precede the writer. A writer that started always
            # finishes its file, including while the application shuts down.
            if not absent and mode != "cancel_write" and not target.is_file():
                raise Failure("saved_file_missing", mode=mode)
            if target.is_file():
                verify_saved(args.reader_url, target, mode)


if __name__ == "__main__":
    run("save_controller", main)
