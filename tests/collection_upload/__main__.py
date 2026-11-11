"""Verify the recovered collection HTTP contract and streamed multipart upload."""

import json
import subprocess
import tempfile
import threading
import time
import uuid
from email.parser import BytesParser
from email.policy import default
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from tests.support import Failure, Parser, checked, run

PAYLOAD = bytes(range(256)) * 128


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(
        self,
        payload: bytes | None = PAYLOAD,
        progress_root: Path | None = None,
        job_id: str | None = "12345678-1234-1234-1234-123456789abc",
    ) -> None:
        super().__init__(("127.0.0.1", 0), Handler)
        self.requests: dict[str, list[str]] = {}
        self.failures: list[str] = []
        self.payload = payload
        self.progress_root = progress_root
        self.uploaded: dict[str, bytes] = {}
        self.sizes: dict[str, int] = {}
        self.job_id = job_id

    def handle_error(self, request: object, client_address: object) -> None:
        self.failures.append("http_handler_exception")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_POST(self) -> None:
        server = self.server
        assert isinstance(server, Server)
        _, case, stage = self.path.split("/")
        server.requests.setdefault(case, []).append(stage)
        if self.headers.get("Authorization"):
            server.failures.append("unexpected_authorization")
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if stage == "request":
            description = json.loads(body)
            size = description.get("size")
            if not isinstance(size, int) or size <= 0:
                server.failures.append("collection_request_size")
                size = 0
            server.sizes[case] = size
            job_id = description.get("job_id")
            try:
                if not isinstance(job_id, str) or str(uuid.UUID(job_id)) != job_id:
                    server.failures.append("collection_request_job_id")
            except ValueError:
                server.failures.append("collection_request_job_id")
            if (
                description
                != {
                    "job_id": server.job_id if server.job_id is not None else job_id,
                    "materialCode": "FLGPBK05",
                    "machineTypeId": "FORM-4-0",
                    "size": len(server.payload) if server.payload is not None else size,
                }
                or self.headers.get("Content-Type") != "application/json"
            ):
                server.failures.append("collection_request_schema")
            if case == "disconnected":
                self.close_connection = True
                return
            fields: dict[str, object] = {
                "key": "scene.form",
                "policy": "fixture-policy",
                "extra": "λ",
            }
            params: dict[str, object] = {
                "url": f"http://127.0.0.1:{server.server_port}/{case}/upload",
                "fields": fields,
            }
            result: dict[str, object] = {
                "status": "ACCEPTED",
                "s3_uri": "s3://fixture/scene.form",
                "s3_key": "scene.form",
                "params": params,
            }
            if case == "rejected":
                result = {"status": "REJECTED", "reason": "Fixture quota"}
            elif case == "missing_status":
                result = {}
            elif case == "invalid_fields":
                fields["policy"] = 1
            elif case == "missing_url":
                del params["url"]
            response = (
                b"not json" if case == "malformed" else json.dumps(result).encode()
            )
        else:
            message = BytesParser(policy=default).parsebytes(
                f"Content-Type: {self.headers['Content-Type']}\r\n\r\n".encode() + body
            )
            parts = list(message.iter_parts())
            parts_by_name = {
                part.get_param("name", header="content-disposition"): part.get_payload(
                    decode=True
                )
                for part in parts
            }
            uploaded = parts_by_name.get("file")
            if not isinstance(uploaded, bytes):
                server.failures.append("collection_form_missing")
                uploaded = b""
            server.uploaded[case] = uploaded
            if (
                parts_by_name
                != {
                    "key": b"scene.form",
                    "policy": b"fixture-policy",
                    "extra": "λ".encode(),
                    "file": server.payload if server.payload is not None else uploaded,
                }
                or parts[-1].get_param("name", header="content-disposition") != "file"
                or parts[-1].get_filename() is not None
            ):
                server.failures.append("collection_multipart_schema")
            if len(uploaded) != server.sizes[case]:
                server.failures.append("collection_upload_size")
            response = b""
        if server.progress_root is not None:
            (server.progress_root / case / "stage").write_text(stage)
        if case in ("cancel_" + stage, "shutdown_" + stage):
            time.sleep(1)
        try:
            self.send_response(503 if case == stage + "_error" else 200)
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)
        except BrokenPipeError, ConnectionResetError:
            pass


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    server = Server()
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with tempfile.TemporaryDirectory(
            prefix="morpfer-collection-upload-"
        ) as directory:
            form = Path(directory) / "fixture-λ.form"
            form.write_bytes(PAYLOAD)
            command = [str(args.binary.resolve())]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
            checked(
                subprocess.run(
                    [
                        *command,
                        "--endpoint",
                        f"http://127.0.0.1:{server.server_port}",
                        "--form",
                        str(form),
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=90,
                ),
                "collection_upload",
                silent_stderr=True,
            )
    finally:
        server.shutdown()
        thread.join()
    if server.failures:
        raise Failure("collection_http_fixture_failed", codes=server.failures)
    expected = {
        case: ["request", "upload"]
        if case in ("accepted", "upload_error", "cancel_upload")
        else ["request"]
        for case in (
            "accepted",
            "rejected",
            "malformed",
            "missing_status",
            "invalid_fields",
            "missing_url",
            "request_error",
            "upload_error",
            "disconnected",
            "cancel_request",
            "cancel_upload",
        )
    }
    if server.requests != expected:
        raise Failure(
            "collection_request_sequence", expected=expected, actual=server.requests
        )


if __name__ == "__main__":
    run("collection_upload", main)
