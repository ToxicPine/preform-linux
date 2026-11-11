"""Verify support snapshots, per-volume overrides, resets and desktop Qt contracts."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import cast
from urllib.request import Request, urlopen

from tests.project_load.__main__ import Project, post
from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract
from tests.translation.__main__ import fixture


def supported_fixture(server: str, root: Path) -> Path:
    source, _ = fixture(server, root, "sla")
    scenes = cast(Project, post(server, "scene/open", {"file": str(source)}))["scenes"]
    try:
        for scene in scenes:
            post(
                server,
                "scene/model/auto-support",
                {
                    "scene_id": scene["scene_id"],
                    "height_above_raft_mm": 5,
                    "density": 0.79,
                    "touchpoint_size_mm": 0.58,
                },
            )
        post(
            server,
            "scene/save",
            {"scene_ids": [scene["scene_id"] for scene in scenes], "file": str(source)},
        )
        return source
    finally:
        for scene in scenes:
            request = Request(
                server.rstrip("/") + "/v1/scene/delete/",
                data=json.dumps({"scene_id": scene["scene_id"]}).encode(),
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
    with tempfile.TemporaryDirectory(prefix="morpfer-support-tracker-") as directory:
        root = Path(directory)
        source = supported_fixture(args.reader_url, root)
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
                },
                capture_output=True,
                text=True,
                timeout=180,
                check=False,
            ),
            "support_tracker",
            silent_stderr=True,
        )
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            expected["PreForm::LibPreForm::SupportSettingsTracker"],
            json.loads((root / "contract.json").read_text()),
        )


if __name__ == "__main__":
    run("support_tracker", main)
