"""Exercise real native manufacturing tasks without contacting Form Now."""

import json
import os
import subprocess
import tempfile
import threading
import time
from email.parser import BytesParser
from email.policy import default
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import cast

from tests.http_project.__main__ import post
from tests.model_fit.__main__ import mesh
from tests.support import Failure, Parser, checked, run


class TaskServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self) -> None:
        super().__init__(("127.0.0.1", 0), TaskHandler)
        self.requests: dict[str, list[str]] = {}
        self.failures: list[str] = []
        self.uploaded: dict[str, bytes] = {}

    def handle_error(self, request: object, client_address: object) -> None:
        self.failures.append("http_handler_exception")


class TaskHandler(BaseHTTPRequestHandler):
    @property
    def fixture(self) -> TaskServer:
        return cast(TaskServer, self.server)

    def log_message(self, format: str, *args: object) -> None:
        pass

    def expect(self, valid: bool, code: str) -> None:
        if not valid:
            self.fixture.failures.append(code)

    def respond(self, case: str, stage: str, body: bytes) -> None:
        self.fixture.requests.setdefault(case, []).append(stage)
        if case in ("cancel_" + stage, "shutdown_" + stage):
            time.sleep(1)
        try:
            self.send_response(503 if case == stage + "_error" else 200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError, ConnectionResetError:
            pass

    def do_POST(self) -> None:
        case = self.headers.get("Authorization", "").removeprefix("Bearer ")
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if len(body) != int(self.headers.get("Content-Length", "0")):
            return
        if self.path == "/preform/part-files":
            message = BytesParser(policy=default).parsebytes(
                f"Content-Type: {self.headers['Content-Type']}\r\n\r\n".encode() + body
            )
            parts = {
                part.get_param("name", header="content-disposition"): cast(
                    bytes, part.get_payload(decode=True)
                )
                for part in message.iter_parts()
            }
            blob = json.loads(parts["model_data_blob"])
            self.expect(
                blob["numVisibleModels"] == 1
                and abs(blob["modelsVolume_withSupports_mm3"] - 125) < 0.001,
                "native_snapshot_payload",
            )
            self.expect(
                parts["thumbnail"].startswith(b"\x89PNG\r\n\x1a\n")
                and len(parts["thumbnail"]) > 1000,
                "native_rendered_preview",
            )
            response = json.dumps(
                {
                    "url": f"http://127.0.0.1:{self.fixture.server_port}/storage/{case}",
                    "guid": case,
                }
            ).encode()
            self.respond(case, "part", response)
        elif self.path == "/preform/checkout":
            self.expect(
                json.loads(body) == {"part_file_id": case}, "native_checkout_id"
            )
            self.respond(
                case,
                "checkout",
                b"invalid"
                if case == "invalid_checkout"
                else b'{"checkout_url":"https://checkout.invalid/native"}',
            )
        else:
            self.fixture.failures.append("unexpected_post_route")
            self.respond(case, "unknown", b"{}")

    def do_PUT(self) -> None:
        case = self.path.removeprefix("/storage/")
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if len(body) != int(self.headers.get("Content-Length", "0")):
            return
        self.expect(self.headers.get("Authorization") is None, "storage_bearer")
        self.fixture.uploaded[case] = body
        self.respond(case, "form", b"")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    with (
        tempfile.TemporaryDirectory(prefix="morpfer-manufacturing-task-") as directory,
        TaskServer() as server,
    ):
        root = Path(directory)
        temporary = root / "temporary"
        temporary.mkdir()
        source, project = root / "quoted.stl", root / "quoted.form"
        mesh(source, 5, "cube")
        scene = post(
            args.reader_url,
            "scene/create",
            {
                "machine_type": "FORM-4-0",
                "material_code": "FLGPBK05",
                "layer_thickness_mm": 0.1,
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
                {"scene_ids": [scene], "file": str(project)},
            )
        finally:
            post(args.reader_url, "scene/delete", {"scene_id": scene}, method="DELETE")
        command = [str(args.binary.resolve())]
        if args.runner is not None:
            command.insert(0, str(args.runner.resolve()))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for scenario in (
                "suite",
                "shutdown_unstarted",
                "shutdown_save",
                "shutdown_part",
                "shutdown_form",
                "shutdown_checkout",
            ):
                checked(
                    subprocess.run(
                        [
                            *command,
                            "--resources",
                            str(args.resources.resolve()),
                            "--vendor-library",
                            str(args.vendor_library.resolve()),
                            "--project",
                            project.as_uri(),
                            *([] if scenario == "suite" else ["--scenario", scenario]),
                        ],
                        env=os.environ
                        | {
                            "PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT": f"http://127.0.0.1:{server.server_port}",
                            "PREFORM_CRASH_DSN": "",
                            "XDG_CONFIG_HOME": str(root / "config"),
                            "XDG_DATA_HOME": str(root / "data"),
                            "XDG_CACHE_HOME": str(root / "cache"),
                            "TMPDIR": str(temporary),
                        },
                        capture_output=True,
                        text=True,
                        timeout=240,
                        check=False,
                    ),
                    "manufacturing_task",
                    silent_stderr=True,
                )
                remaining = list(temporary.glob("morpfer-manufacturing-*"))
                if remaining:
                    raise Failure(
                        "manufacturing_temporary_files_leaked",
                        scenario=scenario,
                        count=len(remaining),
                    )
        finally:
            server.shutdown()
            thread.join()
        if server.failures:
            raise Failure("manufacturing_task_fixture_failed", codes=server.failures)
        # Validate actual native FORM output with the independent upstream reader.
        # FORM has no promised text magic; accepting a guessed header is weaker
        # than reopening the transmitted bytes and checking their model/settings.
        for case in ("success", "caller_deleted"):
            saved = root / f"uploaded-{case}.form"
            saved.write_bytes(server.uploaded[case])
            opened = cast(
                list[dict[str, object]],
                post(args.reader_url, "scene/open", {"file": str(saved)})["scenes"],
            )
            try:
                if len(opened) != 1:
                    raise Failure("manufacturing_uploaded_scene_count", scenario=case)
                models = post(
                    args.reader_url,
                    "scene/model/list",
                    {"scene_id": opened[0]["scene_id"]},
                )["models"]
                if not isinstance(models, list) or len(models) != 1:
                    raise Failure("manufacturing_uploaded_model_count", scenario=case)
                settings = cast(dict[str, object], opened[0]["scene_settings"])
                if (
                    settings.get("material_code") != "FLGPBK05"
                    or float(cast(str, settings.get("layer_thickness_mm"))) != 0.1
                ):
                    raise Failure(
                        "manufacturing_uploaded_settings",
                        scenario=case,
                        actual=settings,
                    )
            finally:
                for opened_scene in opened:
                    post(
                        args.reader_url,
                        "scene/delete",
                        {"scene_id": opened_scene["scene_id"]},
                        method="DELETE",
                    )
        for case in (
            "success",
            "caller_deleted",
            "part_error",
            "form_error",
            "checkout_error",
            "invalid_checkout",
        ):
            expected = (
                ["part"]
                if case == "part_error"
                else ["part", "form"]
                if case == "form_error"
                else ["part", "form", "checkout"]
            )
            if server.requests.get(case) != expected:
                raise Failure(
                    "manufacturing_task_sequence",
                    scenario=case,
                    actual=server.requests.get(case),
                    expected=expected,
                )
        if "cancel_before" in server.requests or "unstarted" in server.requests:
            raise Failure("manufacturing_unstarted_task_dispatched")


if __name__ == "__main__":
    run("manufacturing_task", main)
