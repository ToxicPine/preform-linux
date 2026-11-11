"""Verify real SDK project saving, write failures, and FORM content recognition."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import TypedDict, cast
from urllib.request import Request, urlopen

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


class OpenedScene(TypedDict):
    scene_name: str
    scene_settings: dict[str, object]


class OpenedProject(TypedDict):
    scenes: list[OpenedScene]


def inspect_project(reader: str, path: Path) -> list[OpenedScene]:
    request = Request(
        reader.rstrip("/") + "/v1/scene/open/",
        data=json.dumps({"file": str(path)}).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urlopen(request, timeout=60) as response:
        return cast(OpenedProject, json.load(response))["scenes"]


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument(
        "--reader-url",
        help="Independent upstream server used to inspect saved projects",
    )
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="preform-project-") as directory:
        root = Path(directory)
        environment = os.environ.copy()
        environment["XDG_CONFIG_HOME"] = directory
        command = [
            str(args.binary.resolve()),
            "--resources",
            str(args.resources.resolve()),
            "--vendor-library",
            str(args.vendor_library.resolve()),
            "--qml",
            Path(__file__).with_name("main.qml").resolve().as_uri(),
        ]
        project = root / "project-λ.form"
        canceled = root / "canceled.form"
        selections = {
            "subset": ["Secondary β"],
            "reverse": ["Secondary β", "Primary λ"],
            "invalid": ["Primary λ", "Secondary β"],
        }
        for phase in ["save", "recognize"]:
            if phase == "save":
                options = [
                    "--save-url",
                    project.as_uri(),
                    "--failure-url",
                    (root / "missing" / "project.form").as_uri(),
                    "--cancel-url",
                    canceled.as_uri(),
                ]
                for name in selections:
                    options.extend([f"--{name}-url", (root / f"{name}.form").as_uri()])
            else:
                if not project.is_file() or project.stat().st_size == 0:
                    raise Failure("saved_project_missing", file=str(project))
                if args.reader_url:
                    original = inspect_project(args.reader_url, project)
                    if [scene["scene_name"] for scene in original] != [
                        "Primary λ",
                        "Secondary β",
                    ]:
                        raise Failure(
                            "saved_volume_order",
                            actual=[scene["scene_name"] for scene in original],
                        )
                    settings = {
                        scene["scene_name"]: scene["scene_settings"]
                        for scene in original
                    }
                    for name, expected in selections.items():
                        saved = inspect_project(args.reader_url, root / f"{name}.form")
                        if [scene["scene_name"] for scene in saved] != expected:
                            raise Failure(
                                "export_volume_order",
                                phase=name,
                                expected=expected,
                                actual=[scene["scene_name"] for scene in saved],
                            )
                        if any(
                            scene["scene_settings"] != settings[scene["scene_name"]]
                            for scene in saved
                        ):
                            raise Failure("export_settings_changed", phase=name)
                renamed = project.with_suffix(".stl")
                project.rename(renamed)
                options = ["--inspect-url", renamed.as_uri()]
            result = subprocess.run(
                [*command, *options],
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=60,
            )
            checked(result, "project-" + phase)
            if canceled.exists():
                raise Failure("canceled_save_wrote_file", file=str(canceled))


if __name__ == "__main__":
    run_case("project_save", main)
