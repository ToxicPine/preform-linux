"""Verify the SDK REST service edits the live desktop project and undo history."""

from __future__ import annotations

import json
import os
import select
import shutil
import socket
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from http.client import RemoteDisconnected
from pathlib import Path
from typing import TypedDict, cast
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from tests.model_fit.__main__ import mesh
from tests.support import Failure, Parser, run
from tests.support.meta_contract import check_contract


class VolumeState(TypedDict):
    id: str
    models: int


class HttpState(TypedDict):
    running: bool
    port: int
    url: str
    error: int
    error_text: str
    started: bool
    running_changes: int
    error_changes: int
    clipboard: str
    clipboard_available: bool


class DesktopState(TypedDict):
    sequence: int
    volumes: list[VolumeState]
    active: int
    can_undo: bool
    can_redo: bool
    http: HttpState


def post(
    endpoint: str, route: str, body: dict[str, object], *, method: str = "POST"
) -> dict[str, object]:
    request = Request(
        endpoint + "/v1/" + route + "/",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
        method=method,
    )
    try:
        with urlopen(request, timeout=120) as response:
            payload = response.read()
            return cast(dict[str, object], json.loads(payload)) if payload else {}
    except HTTPError as failure:
        raise Failure("http_status", route=route, status=failure.code) from None
    except URLError as failure:
        raise Failure(
            "http_transport", route=route, type=type(failure.reason).__name__
        ) from None
    except (RemoteDisconnected, ConnectionError) as failure:
        raise Failure(
            "http_transport", route=route, type=type(failure).__name__
        ) from None


def read_json(path: Path, process: subprocess.Popen[bytes], deadline: float) -> object:
    while time.monotonic() < deadline:
        if path.exists():
            return json.loads(path.read_text())
        if process.poll() is not None:
            raise Failure("probe_exited", exit_code=process.returncode)
        time.sleep(0.02)
    raise Failure("probe_response_deadline", file=path.name)


class Desktop:
    def __init__(self, root: Path, process: subprocess.Popen[bytes]) -> None:
        self.root = root
        self.process = process
        self.sequence = 0

    def command(self, operation: str = "state", *, port: int = 0) -> DesktopState:
        self.sequence += 1
        path = self.root / "command.pending"
        path.write_text(
            json.dumps(
                {"sequence": self.sequence, "operation": operation, "port": port}
            )
        )
        path.replace(self.root / "command.json")
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            state = cast(
                DesktopState,
                read_json(self.root / "state.json", self.process, deadline),
            )
            if state["sequence"] == self.sequence:
                return state
            if self.process.poll() is not None:
                raise Failure("probe_exited", exit_code=self.process.returncode)
            time.sleep(0.02)
        raise Failure("desktop_command_deadline", operation=operation)

    def expect(self, scene: str, models: int, operation: str = "state") -> None:
        state = self.command(operation)
        counts = {volume["id"]: volume["models"] for volume in state["volumes"]}
        if counts.get(scene) != models:
            raise Failure("desktop_model_count", expected=models, state=state)


def verify(root: Path, command: list[str], environment: dict[str, str]) -> None:
    with (root / "stdout").open("wb") as stdout, (root / "stderr").open("wb") as stderr:
        process = subprocess.Popen(
            command, env=environment, stdout=stdout, stderr=stderr
        )
        try:
            ready = cast(
                dict[str, int],
                read_json(root / "ready.json", process, time.monotonic() + 120),
            )
            endpoint = f"http://127.0.0.1:{ready['port']}"
            desktop = Desktop(root, process)
            initial = desktop.command()
            if len(initial["volumes"]) != 1 or initial["can_undo"]:
                raise Failure("initial_desktop_state", state=initial)
            port = ready["port"]
            original = initial["http"]
            same = desktop.command("start", port=port)["http"]
            if (
                not same["started"]
                or same["running_changes"] != original["running_changes"]
            ):
                raise Failure("http_same_port_not_idempotent", state=same)
            other = desktop.command("start", port=1024 if port != 1024 else 1025)[
                "http"
            ]
            if other["started"] or other["error"] != 2 or other["port"] != port:
                raise Failure("http_running_port_changed", state=other)
            if original["clipboard_available"]:
                copied = desktop.command("clipboard")["http"]
                if copied["clipboard"] != f"http://localhost:{port}":
                    raise Failure("http_clipboard_mismatch", state=copied)
            scene = cast(
                str,
                post(
                    endpoint,
                    "scene/create",
                    {
                        "machine_type": "FORM-4-0",
                        "material_code": "FLGPBK05",
                        "layer_thickness_mm": 0.1,
                    },
                )["scene_id"],
            )
            desktop.expect(scene, 0)
            source = root / "cube.stl"
            mesh(source, 20, "cube")
            import_body: dict[str, object] = {
                "scene_id": scene,
                "file": str(source),
                "name": "HTTP cube",
            }
            post(endpoint, "scene/model/import", import_body)
            desktop.expect(scene, 1)
            with ThreadPoolExecutor(max_workers=3) as pool:
                imports = [
                    pool.submit(
                        post,
                        endpoint,
                        "scene/model/import",
                        import_body | {"name": f"Concurrent cube {index}"},
                    )
                    for index in range(3)
                ]
                for imported in imports:
                    imported.result(timeout=120)
            desktop.expect(scene, 4)
            desktop.expect(scene, 3, "undo")
            desktop.expect(scene, 4, "redo")
            models = post(endpoint, "scene/model/list", {"scene_id": scene})["models"]
            if not isinstance(models, list) or len(models) != 4:
                raise Failure("rest_undo_visibility")
            target = root / "http-desktop.form"
            post(endpoint, "scene/save", {"scene_ids": [scene], "file": str(target)})
            if not target.exists() or target.stat().st_size < 1000:
                raise Failure("desktop_project_save_failed")
            opened = cast(
                list[dict[str, str]],
                post(endpoint, "scene/open", {"file": str(target)})["scenes"],
            )
            if len(opened) != 1 or opened[0]["scene_id"] == scene:
                raise Failure("desktop_import_identity", scenes=opened)
            imported_scene = opened[0]["scene_id"]
            desktop.expect(imported_scene, 4)
            removed_import = desktop.command("undo")
            if len(removed_import["volumes"]) != 2:
                raise Failure("desktop_import_undo", state=removed_import)
            desktop.expect(imported_scene, 4, "redo")
            desktop.command("undo")
            post(endpoint, "scene/delete", {"scene_id": scene}, method="DELETE")
            deleted = desktop.command()
            if len(deleted["volumes"]) != 1:
                raise Failure("desktop_delete_failed", state=deleted)
            try:
                post(endpoint, "scene/model/list", {"scene_id": scene})
            except Failure as failure:
                if failure.code != "http_status" or failure.details["status"] not in (
                    400,
                    404,
                ):
                    raise
            else:
                raise Failure("http_deleted_scene_accepted")
            desktop.expect(scene, 4, "undo")
            desktop.command("redo")
            desktop.expect(scene, 4, "undo")
            stopped = desktop.command("stop")["http"]
            if stopped["running"] or stopped["port"] or stopped["url"]:
                raise Failure("http_stop_state", state=stopped)
            for invalid in (-1, 0, 1023, 65536):
                rejected = desktop.command("start", port=invalid)["http"]
                if rejected["started"] or rejected["error"] != 2 or rejected["running"]:
                    raise Failure(
                        "http_invalid_port_accepted", port=invalid, state=rejected
                    )
            with socket.socket() as occupied:
                occupied.bind(("127.0.0.1", 0))
                occupied.listen()
                rejected = desktop.command("start", port=occupied.getsockname()[1])[
                    "http"
                ]
                if rejected["started"] or rejected["error"] != 1 or rejected["running"]:
                    raise Failure("http_port_in_use_not_reported", state=rejected)
            restarted = desktop.command("start", port=port)["http"]
            if (
                not restarted["started"]
                or restarted["error"]
                or restarted["error_text"]
            ):
                raise Failure("http_restart_failed", state=restarted)
            desktop.expect(scene, 4)
            post(endpoint, "scene/model/list", {"scene_id": scene})
            with ThreadPoolExecutor(max_workers=8) as pool:
                pending = [
                    pool.submit(post, endpoint, "scene/model/import", import_body)
                    for _ in range(8)
                ]
                if all(request.done() for request in pending):
                    raise Failure("http_pending_requests_not_exercised")
                closed = desktop.command("stop")["http"]
                if closed["running"]:
                    raise Failure("http_pending_stop_failed", state=closed)
                for request in pending:
                    try:
                        request.result(timeout=30)
                    except Failure as failure:
                        if failure.code != "http_transport":
                            raise
            if not desktop.command("start", port=port)["http"]["started"]:
                raise Failure("http_pending_restart_failed")
            # Accepted operations can finish after their HTTP clients close.
            # Separate REST/GUI reads are not atomic while commits remain.
            deadline = time.monotonic() + 30
            stable_since = time.monotonic()
            previous_count = -1
            while time.monotonic() < deadline:
                completed = post(endpoint, "scene/model/list", {"scene_id": scene})[
                    "models"
                ]
                state = desktop.command()
                count = next(
                    volume["models"]
                    for volume in state["volumes"]
                    if volume["id"] == scene
                )
                if not isinstance(completed, list) or not 4 <= count <= 12:
                    raise Failure("http_pending_model_count", state=state)
                if count != previous_count or count != len(completed):
                    stable_since = time.monotonic()
                elif time.monotonic() - stable_since >= 1:
                    break
                previous_count = count
                time.sleep(0.05)
            else:
                raise Failure("http_pending_commits_not_settled")
            for _ in range(20):
                if not desktop.command()["can_undo"]:
                    break
                desktop.command("undo")
            pristine = desktop.command()
            if pristine["can_undo"] or pristine["volumes"] != initial["volumes"]:
                raise Failure("desktop_pristine_restore", state=pristine)
            restored = cast(
                list[dict[str, str]],
                post(endpoint, "scene/open", {"file": str(target)})["scenes"],
            )
            if len(restored) != 1:
                raise Failure("desktop_pristine_import_count", scenes=restored)
            default_id = initial["volumes"][0]["id"]
            desktop.expect(default_id, 4)
            if len(desktop.command()["volumes"]) != 1:
                raise Failure("desktop_pristine_volume_not_replaced")
            desktop.expect(default_id, 0, "undo")
            desktop.expect(default_id, 4, "redo")
            # A client can disappear while another request still owns a lease.
            # Keep the listener running and verify later requests still work.
            body = import_body | {"scene_id": default_id}
            with ThreadPoolExecutor(max_workers=8) as pool:
                queued = [
                    pool.submit(post, endpoint, "scene/model/import", body)
                    for _ in range(8)
                ]
                payload = json.dumps(body).encode()
                with socket.create_connection(
                    ("127.0.0.1", port), timeout=10
                ) as abandoned:
                    abandoned.sendall(
                        b"POST /v1/scene/model/import/ HTTP/1.1\r\n"
                        b"Host: localhost\r\nContent-Type: application/json\r\n"
                        b"Content-Length: "
                        + str(len(payload)).encode()
                        + b"\r\n\r\n"
                        + payload
                    )
                    select.select([abandoned], [], [], 0.05)
                for request in queued:
                    request.result(timeout=30)
            time.sleep(0.5)
            remaining = post(endpoint, "scene/model/list", {"scene_id": default_id})[
                "models"
            ]
            if not isinstance(remaining, list) or not 12 <= len(remaining) <= 13:
                raise Failure("http_peer_disconnect_corrupted_project")
            desktop.command("quit")
            code = process.wait(timeout=60)
            if code != 0:
                raise Failure("probe_exit", exit_code=code)
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=10)
    if (root / "stdout").stat().st_size or (root / "stderr").stat().st_size:
        raise Failure("unexpected_probe_output")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    root = Path(tempfile.mkdtemp(prefix="morpfer-http-project-"))
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
        "--output-root",
        str(root),
    ]
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    command += ["--http-port", str(port)]
    environment = os.environ | {
        "XDG_CONFIG_HOME": str(root / "config"),
        "XDG_DATA_HOME": str(root / "data"),
        "XDG_CACHE_HOME": str(root / "cache"),
        "DISABLE_PREFORMSERVER_TELEMETRY": "1",
        "PREFORM_CRASH_DSN": "",
    }
    try:
        verify(root, command, environment)
        expected = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]["PreForm::LibPreForm::EmbeddedHttpServer"]
        observed = json.loads((root / "contract.json").read_text())
        check_contract(expected, observed)
        if observed["enums"] != [
            {
                "name": item["name"],
                "scoped": bool(item["flags"] & 2),
                "values": item["values"],
            }
            for item in expected["enums"]
        ]:
            raise Failure("http_enum_contract_mismatch")
    except Failure as failure:
        failure.details["diagnostics"] = str(root)
        raise
    else:
        shutil.rmtree(root)


if __name__ == "__main__":
    run("http_project", main)
