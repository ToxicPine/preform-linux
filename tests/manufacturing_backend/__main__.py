"""Exercise the desktop manufacturing transport against a local HTTP fixture."""

import json
import os
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import TypedDict, cast

from tests.support import Failure, Parser, checked, run


class QuoteRequestRecord(TypedDict):
    case: object
    path: str
    content_type: str | None
    authorization: str | None
    payload: dict[str, object]


def require(condition: bool, code: str) -> None:
    if not condition:
        raise Failure(code)


class QuoteServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self) -> None:
        super().__init__(("127.0.0.1", 0), QuoteHandler)
        self.requests: list[QuoteRequestRecord] = []
        self.failures: list[str] = []

    def handle_error(self, request: object, client_address: object) -> None:
        self.failures.append("http_handler_exception")


class QuoteHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_POST(self) -> None:
        server = self.server
        assert isinstance(server, QuoteServer)
        payload = cast(
            dict[str, object],
            json.loads(self.rfile.read(int(self.headers["Content-Length"]))),
        )
        case = payload["case"]
        server.requests.append(
            {
                "case": case,
                "path": self.path,
                "content_type": self.headers.get("Content-Type"),
                "authorization": self.headers.get("Authorization"),
                "payload": payload,
            }
        )
        if case == "disconnected":
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if case == "canceled":
            time.sleep(1)
        status = 503 if case == "http_error" else 200
        if case == "malformed":
            body = b"not json"
        else:
            response = (
                {"error": "Material is not available for quoting"}
                if case == "unsupported"
                else {"error": "Retry later"}
                if case in ("rejected", "http_error")
                else {
                    "price": "12.5",
                    "lead_time_days": "7",
                    "customQuoteText": "Local λ",
                }
            )
            body = json.dumps(response).encode()
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError, ConnectionResetError:
            pass


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with QuoteServer() as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            checked(
                subprocess.run(
                    command,
                    env=os.environ
                    | {
                        "PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT": f"http://127.0.0.1:{server.server_port}///"
                    },
                    capture_output=True,
                    text=True,
                    timeout=90,
                    check=False,
                ),
                "manufacturing_backend",
                silent_stderr=True,
            )
        finally:
            server.shutdown()
            thread.join()
        require(not server.failures, "manufacturing_http_fixture_failed")
        expected = [
            "accepted",
            "anonymous",
            "unsupported",
            "rejected",
            "malformed",
            "http_error",
            "disconnected",
            "canceled",
        ]
        require(
            [item["case"] for item in server.requests] == expected,
            "manufacturing_request_sequence",
        )
        for item in server.requests:
            require(item["path"] == "/preform/estimate-quote", "manufacturing_endpoint")
            require(
                item["content_type"] == "application/json", "manufacturing_json_type"
            )
            require(
                item["authorization"]
                == (None if item["case"] == "anonymous" else "Bearer fixture-token"),
                "manufacturing_authorization",
            )
            require(
                item["payload"]["quantity"] == 3
                and item["payload"]["material"] == "FLGPBK05",
                "manufacturing_request_payload",
            )


if __name__ == "__main__":
    run("manufacturing_backend", main)
