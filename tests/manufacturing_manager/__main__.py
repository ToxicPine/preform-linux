"""Verify native manufacturing state and the original dialog with a local backend."""

import json
import os
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from typing import cast

from tests.http_project.__main__ import post
from tests.manufacturing_task.__main__ import TaskHandler, TaskServer
from tests.model_fit.__main__ import mesh
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


class QuoteServer(TaskServer):
    def __init__(self) -> None:
        super().__init__()
        self.RequestHandlerClass = QuoteHandler
        self.scenario = "success"
        self.quotes: list[dict[str, object]] = []


class QuoteHandler(TaskHandler):
    @property
    def fixture(self) -> QuoteServer:
        return cast(QuoteServer, self.server)

    def reply(self, body: bytes, status: int = 200) -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError, ConnectionResetError:
            pass

    def respond(self, case: str, stage: str, body: bytes) -> None:
        scenario = self.fixture.scenario
        if scenario == "upload_failure" and stage == "checkout":
            self.fixture.requests.setdefault(case, []).append(stage)
            self.reply(b"{}", 503)
        elif scenario == "upload_cancel" and stage == "form":
            self.fixture.requests.setdefault(case, []).append(stage)
            time.sleep(1)
            self.reply(body)
        else:
            super().respond(case, stage, body)

    def do_GET(self) -> None:
        if self.path.startswith("/control/"):
            self.fixture.scenario = self.path.removeprefix("/control/")
            self.reply(b"{}")
        elif self.path == "/state":
            self.reply(json.dumps({"quotes": self.fixture.quotes}).encode())
        else:
            self.reply(b"{}", 404)

    def do_POST(self) -> None:
        if self.path != "/preform/estimate-quote":
            super().do_POST()
            return
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if len(body) != int(self.headers.get("Content-Length", "0")):
            return
        description = json.loads(body)
        scenario = self.fixture.scenario
        self.fixture.quotes.append(
            {
                "scenario": scenario,
                "authorization": self.headers.get("Authorization"),
                "material": description["material"],
                "volume": description["modelsVolume_withSupports_mm3"],
            }
        )
        self.expect(description["quantity"] == 1, "quote_quantity")
        if scenario == "slow":
            time.sleep(1)
        if scenario == "unsupported":
            self.reply(b'{"error":"The selected resin is not available for quoting"}')
        elif scenario == "reject":
            self.reply(b'{"error":"Local quote fixture rejection"}')
        elif scenario == "http_error":
            self.reply(b"{}", 503)
        elif scenario == "invalid":
            self.reply(b"[]")
        else:
            self.reply(
                json.dumps(
                    {
                        "price": 999
                        if scenario == "slow"
                        else 3.75
                        if scenario == "geometry"
                        else 12.5,
                        "lead_time_days": 7,
                        "customQuoteText": "Fixture quote λ",
                    }
                ).encode()
            )


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    with (
        tempfile.TemporaryDirectory(
            prefix="morpfer-manufacturing-manager-"
        ) as directory,
        QuoteServer() as server,
    ):
        root = Path(directory)
        projects: list[Path] = []
        for name, size, material in (
            ("first", 5, "FLGPBK05"),
            ("geometry", 3, "FLGPBK05"),
            ("material", 3, "FLGPGR05"),
        ):
            source, project = root / f"{name}.stl", root / f"{name}.form"
            mesh(source, size, "cube")
            scene = post(
                args.reader_url,
                "scene/create",
                {
                    "machine_type": "FORM-4-0",
                    "material_code": material,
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
                post(
                    args.reader_url,
                    "scene/delete",
                    {"scene_id": scene},
                    method="DELETE",
                )
            projects.append(project)
        command = [str(args.binary.resolve())]
        if args.runner is not None:
            command.insert(0, str(args.runner.resolve()))
        endpoint = f"http://127.0.0.1:{server.server_port}"
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for scenario in ("manager", "success", "failure", "cancel"):
                server.scenario = {
                    "failure": "upload_failure",
                    "cancel": "upload_cancel",
                }.get(scenario, "success")
                before = len(server.requests.get("", []))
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
                                Path(__file__).with_name("main.qml")
                                if scenario == "manager"
                                else Path(__file__).parent / "state/main.qml"
                            )
                            .resolve()
                            .as_uri(),
                            "--scenario",
                            scenario,
                            "--test-root",
                            root.as_uri() + "/",
                            "--backend",
                            endpoint,
                            *[
                                argument
                                for name, project in zip(
                                    ("first", "geometry", "material"),
                                    projects,
                                    strict=True,
                                )
                                for argument in (f"--{name}-project", project.as_uri())
                            ],
                        ],
                        env=os.environ
                        | {
                            "PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT": endpoint,
                            "PREFORM_CRASH_DSN": "",
                            "LANG": "en_US.UTF-8",
                            "LC_ALL": "en_US.UTF-8",
                            "XDG_CONFIG_HOME": str(root / scenario / "config"),
                            "XDG_DATA_HOME": str(root / scenario / "data"),
                            "XDG_CACHE_HOME": str(root / scenario / "cache"),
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
                    "manufacturing_" + scenario,
                    silent_stderr=True,
                )
                stages = server.requests.get("", [])[before:]
                allowed = (
                    (["part"], ["part", "form"])
                    if scenario == "cancel"
                    else (["part", "form", "checkout"],)
                )
                if stages not in allowed:
                    raise Failure(
                        "manufacturing_order_sequence", scenario=scenario, stages=stages
                    )
        finally:
            server.shutdown()
            thread.join()
        if server.failures:
            raise Failure("manufacturing_manager_fixture_failed", codes=server.failures)
        contracts = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::FormNow::ManufacturingQuoteManager"],
            json.loads((root / "contract.json").read_text()),
            type_aliases={
                "WebDashboard::DashboardConnectionManager*": "PreForm::WebDashboard::DashboardConnectionManager*"
            },
        )
        authorizations = [request["authorization"] for request in server.quotes]
        if (
            not all(
                token in authorizations
                for token in (
                    None,
                    "Bearer fixture-refresh",
                    "Bearer fixture-second-refresh",
                )
            )
            or "Bearer fixture-old" in authorizations
        ):
            raise Failure("manufacturing_login_authorization")
        if not any(
            request["volume"] == 27 and request["scenario"] == "geometry"
            for request in server.quotes
        ):
            raise Failure("manufacturing_geometry_snapshot")
        if not any(request["material"] == "FLGPGR05" for request in server.quotes):
            raise Failure("manufacturing_material_snapshot")


if __name__ == "__main__":
    run("manufacturing_manager", main)
