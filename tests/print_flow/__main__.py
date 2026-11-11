"""Exercise the original Form 4 print state and consent-gated FORM collection."""

import json
import os
import subprocess
import tempfile
import threading
from pathlib import Path

from tests.collection_upload.__main__ import Server
from tests.http_project.__main__ import post
from tests.print_generation.__main__ import project
from tests.support import Failure, Parser, checked, run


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
    with tempfile.TemporaryDirectory(prefix="morpfer-print-flow-") as directory:
        root = Path(directory)
        source = project(args.reader_url, root)
        server = Server(payload=None, job_id=None)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for mode in (
                "declined",
                "accepted",
                "rejected",
                "request_error",
                "upload_error",
                "malformed",
            ):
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
                            "PREFORM_ENV_COLLECTION_ENDPOINT": f"http://127.0.0.1:{server.server_port}/{mode}/request",
                            "XDG_CONFIG_HOME": str(case / "config"),
                            "XDG_DATA_HOME": str(case / "data"),
                            "XDG_CACHE_HOME": str(case / "cache"),
                            "TMPDIR": str(case),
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
                    "print_flow_" + mode,
                    silent_stderr=True,
                )
                record = json.loads((case / "result.json").read_text())
                if record["frames"] <= 0:
                    raise Failure("print_flow_render_missing", mode=mode)
                if list(case.glob("morpfer-collection-*")):
                    raise Failure("print_flow_collection_leaked", mode=mode)
        finally:
            server.shutdown()
            thread.join()
        if server.failures or server.requests != {
            "accepted": ["request", "upload"],
            "rejected": ["request"],
            "request_error": ["request"],
            "upload_error": ["request", "upload"],
            "malformed": ["request"],
        }:
            raise Failure(
                "print_flow_protocol", codes=server.failures, requests=server.requests
            )
        saved = root / "collected.form"
        saved.write_bytes(server.uploaded["accepted"])
        opened = post(args.reader_url, "scene/open", {"file": str(saved)})["scenes"]
        if not isinstance(opened, list) or len(opened) != 1:
            raise Failure("print_flow_archive_scenes")
        scene = opened[0]["scene_id"]
        try:
            models = post(args.reader_url, "scene/model/list", {"scene_id": scene})[
                "models"
            ]
            if not isinstance(models, list) or len(models) != 1:
                raise Failure("print_flow_archive_models")
        finally:
            post(args.reader_url, "scene/delete", {"scene_id": scene}, method="DELETE")


if __name__ == "__main__":
    run("print_flow", main)
