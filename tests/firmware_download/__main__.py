"""Verify SDK firmware downloads against an isolated local HTTP server."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import cast
from urllib.parse import unquote, urlsplit

from tests.support import Failure, Parser, checked, run

PAYLOAD = bytes(range(256)) * 4096


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, root: Path) -> None:
        super().__init__(("127.0.0.1", 0), Handler)
        self.root = root
        self.reports: dict[str, int] = {}
        self.paths: dict[str, set[Path]] = {}
        self.failures: list[str] = []

    def handle_error(self, request: object, client_address: object) -> None:
        self.failures.append("http_handler_exception")


class Handler(BaseHTTPRequestHandler):
    @property
    def fixture(self) -> Server:
        return cast(Server, self.server)

    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_GET(self) -> None:
        case = self.path.strip("/").split("/")[0]
        if self.path.endswith("/redirect"):
            self.send_response(302)
            self.send_header("Location", f"/{case}/firmware.bin")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        status = 404 if case == "missing" else 200
        data = b"not found" if status == 404 else PAYLOAD
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            if case == "cancel":
                for offset in range(0, len(data), 4096):
                    self.wfile.write(data[offset : offset + 4096])
                    self.wfile.flush()
                    threading.Event().wait(0.01)
            else:
                self.wfile.write(data)
        except BrokenPipeError, ConnectionResetError:
            pass

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0"))
        data = json.loads(self.rfile.read(length))
        case = self.path.strip("/")
        parsed = urlsplit(data["url"])
        path = Path(unquote(parsed.path))
        valid = (
            parsed.scheme in ("", "file")
            and path.is_absolute()
            and path.is_relative_to(self.fixture.root)
        )
        if valid:
            valid = path.read_bytes() == PAYLOAD
        if valid:
            self.fixture.reports[case] = self.fixture.reports.get(case, 0) + 1
            self.fixture.paths.setdefault(case, set()).add(path)
        body = json.dumps({"valid": valid}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--case")
    args = parser.parse_args()
    command = [
        str(args.binary.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").as_uri(),
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    cases = ("success", "redirect", "missing", "cancel", "lifetime")
    selected = [case for case in cases if args.case in (None, case)]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    with tempfile.TemporaryDirectory(prefix="preform-firmware-download-") as directory:
        root = Path(directory)
        server = Server(root)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for case in selected:
                folder = root / case
                temporary = folder / "tmp"
                temporary.mkdir(parents=True)
                environment = os.environ | {
                    "PREFORM_CRASH_DSN": "",
                    "TMPDIR": str(temporary),
                    "XDG_CONFIG_HOME": str(folder / "config"),
                    "XDG_DATA_HOME": str(folder / "data"),
                    "XDG_CACHE_HOME": str(folder / "cache"),
                }
                url = f"http://127.0.0.1:{server.server_port}/{case}"
                checked(
                    subprocess.run(
                        [
                            *command,
                            "--source",
                            url
                            + ("/redirect" if case == "redirect" else "/firmware.bin"),
                            "--report",
                            url,
                            "--case",
                            case,
                        ],
                        env=environment,
                        capture_output=True,
                        text=True,
                        check=False,
                        timeout=120,
                    ),
                    "firmware_download_" + case,
                )
                if case not in ("missing", "cancel") and server.reports.get(case) != (
                    2 if case == "lifetime" else 1
                ):
                    raise Failure("download_not_verified", case=case)
                if any(path.exists() for path in server.paths.get(case, set())):
                    raise Failure("temporary_firmware_leaked", case=case)
            if server.failures:
                raise Failure("http_failures", codes=server.failures)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    run("firmware_download", main)
