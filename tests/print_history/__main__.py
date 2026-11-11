"""Verify history contracts, native Dashboard signals/votes and original controls."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
import threading
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import TypedDict, cast

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


class VoteRequest(TypedDict):
    path: str
    fields: dict[str, str]


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--screenshot", type=Path)
    args = parser.parse_args()
    requests: list[VoteRequest] = []
    faults: list[str] = []
    gate = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: object) -> None:
            pass

        def respond(self, value: object) -> None:
            body = json.dumps(value).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except BrokenPipeError, ConnectionResetError:
                with gate:
                    faults.append("client_disconnected")

        def do_GET(self) -> None:
            self.respond([])

        def do_POST(self) -> None:
            payload = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            content_type = self.headers.get("Content-Type", "")
            message = BytesParser(policy=policy.default).parsebytes(
                (
                    "Content-Type: " + content_type + "\r\nMIME-Version: 1.0\r\n\r\n"
                ).encode()
                + payload
            )
            fields: dict[str, str] = {}
            for part in message.walk():
                name = part.get_param("name", header="content-disposition")
                content = part.get_payload(decode=True)
                if isinstance(name, str) and isinstance(content, bytes):
                    fields[name] = content.decode("utf-8")
            with gate:
                requests.append({"path": self.path, "fields": fields})
            self.respond(
                {
                    "print_run": fields.get("print_run", ""),
                    "feedback_url": (
                        f"http://127.0.0.1:{cast(ThreadingHTTPServer, self.server).server_port}/feedback/vote-test"
                        if fields.get("print_run_success") == "FAILURE"
                        else None
                    ),
                }
            )

    class Server(ThreadingHTTPServer):
        daemon_threads = True

        def handle_error(self, request: object, client_address: object) -> None:
            with gate:
                faults.append("http_handler_error")

    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-history-") as directory:
        root = Path(directory)
        thumbnails = []
        for name, color in (("initial", "#8d8d8d"), ("updated", "#656565")):
            path = root / f"{name}.svg"
            path.write_text(
                '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48">'
                f'<rect width="48" height="48" rx="4" fill="{color}"/></svg>\n'
            )
            thumbnails.append(path.as_uri())
        with Server(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                checked(
                    subprocess.run(
                        [
                            *command,
                            "--qml",
                            Path(__file__).with_name("main.qml").resolve().as_uri(),
                            "--resources",
                            str(args.resources.resolve()),
                            "--vendor-library",
                            str(args.vendor_library.resolve()),
                            "--dashboard-root",
                            f"http://127.0.0.1:{server.server_port}",
                            "--test-root",
                            root.as_uri() + "/",
                            "--thumbnail-url",
                            thumbnails[0],
                            "--updated-thumbnail-url",
                            thumbnails[1],
                            *(
                                ["--screenshot", str(args.screenshot.resolve())]
                                if args.screenshot
                                else []
                            ),
                        ],
                        env=os.environ
                        | {
                            "PREFORM_CRASH_DSN": "",
                            "TZ": "UTC",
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
                            "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                            + ";qml.debug=false;qml.info=false",
                        },
                        capture_output=True,
                        text=True,
                        timeout=180,
                        check=False,
                    ),
                    "print_history_main",
                    silent_stderr=True,
                )
            except Failure as error:
                diagnostics = error.details.get("diagnostics")
                if isinstance(diagnostics, str):
                    with gate:
                        (Path(diagnostics) / "http.json").write_text(
                            json.dumps(
                                {"requests": requests, "faults": faults}, indent=2
                            )
                            + "\n"
                        )
                raise
            finally:
                server.shutdown()
                thread.join()
        with gate:
            observed = [
                request["fields"].get("print_run_success") for request in requests
            ]
            if observed != ["FAILURE", "SUCCESS"] or len(requests) != 2 or faults:
                raise Failure(
                    "native_vote_requests",
                    votes=observed,
                    requests=requests,
                    faults=faults,
                )
            if any(
                not request["path"].endswith("/printers/TEST-SERIAL/printsuccess/")
                or request["fields"].get("print_run") != "vote-test"
                or set(request["fields"]) != {"print_run", "print_run_success"}
                for request in requests
            ):
                raise Failure("native_vote_identifiers", requests=requests)
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, filename, superclass in (
            ("PrintHistory", "history.json", "QAbstractListModel"),
            ("FilteredPrintHistory", "filtered.json", "QSortFilterProxyModel"),
            ("PrintData", "data.json", ""),
            ("PrintDataState", "status.json", ""),
        ):
            expected = contracts["PreForm::UI::PrintHistory::" + name]
            actual = json.loads((root / filename).read_text())
            check_contract(expected, actual, superclass=superclass)
            if name == "PrintData" and (
                actual["size"] != 0x110 or actual["meta_flags"] != expected["flags"]
            ):
                raise Failure(
                    "history_gadget_layout",
                    size=actual["size"],
                    flags=actual["meta_flags"],
                )
            if name == "PrintDataState":
                normalized = [
                    {key: value for key, value in enum.items() if key != "alias"}
                    for enum in cast(list[dict[str, object]], expected["enums"])
                ]
                if (
                    normalized != actual["enums"]
                    or actual["type"] != "PreForm::UI::PrintHistory::PrintStatus"
                ):
                    raise Failure(
                        "history_status_contract", expected=normalized, actual=actual
                    )


if __name__ == "__main__":
    run("print_history", main)
