"""Verify the full manufacturing HTTP protocol and cancellation locally."""

import base64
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

from tests.support import Failure, Parser, checked, run

FORM = b"FORM-FIXTURE\0" + bytes(range(256)) * 4096
PREVIEW = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aFR0AAAAASUVORK5CYII="
)
CASES = (
    "success",
    "anonymous",
    "missing_guid",
    "numeric_checkout",
    "empty_checkout",
    "invalid_part",
    "missing_url",
    "part_error",
    "form_error",
    "checkout_error",
    "invalid_checkout",
    "missing_checkout",
    "cancel_part",
    "cancel_form",
    "cancel_checkout",
    "drop_on_form",
    "drop_on_checkout",
)


class UploadServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self) -> None:
        super().__init__(("127.0.0.1", 0), UploadHandler)
        self.requests: dict[str, list[str]] = {case: [] for case in CASES}
        self.failures: list[str] = []

    def handle_error(self, request: object, client_address: object) -> None:
        self.failures.append("http_handler_exception")


class UploadHandler(BaseHTTPRequestHandler):
    @property
    def fixture(self) -> UploadServer:
        return cast(UploadServer, self.server)

    def log_message(self, format: str, *args: object) -> None:
        pass

    def expect(self, valid: bool, code: str) -> None:
        if not valid:
            self.fixture.failures.append(code)

    def body(self) -> bytes:
        return self.rfile.read(int(self.headers.get("Content-Length", "0")))

    def respond(self, body: bytes, status: int = 200, *, delay: bool = False) -> None:
        if delay:
            time.sleep(1)
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError, ConnectionResetError:
            pass

    def do_POST(self) -> None:
        body = self.body()
        if len(body) != int(self.headers.get("Content-Length", "0")):
            return  # A stage callback canceled the request during dispatch.
        if self.path == "/preform/part-files":
            self.part_file(body)
        elif self.path == "/preform/checkout":
            self.checkout(body)
        else:
            self.fixture.failures.append("unexpected_post_route")
            self.respond(b"{}", 404)

    def part_file(self, body: bytes) -> None:
        content_type = self.headers.get("Content-Type", "")
        message = BytesParser(policy=default).parsebytes(
            f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode() + body
        )
        parts = list(message.iter_parts())
        names = [part.get_param("name", header="content-disposition") for part in parts]
        self.expect(
            names
            == [
                "file_name",
                "file_type",
                "machine_type_id",
                "volume_ml",
                "unsupported_volume_ml",
                "size_width_mm",
                "size_height_mm",
                "size_depth_mm",
                "model_data_blob",
                "thumbnail",
            ],
            "multipart_fields_or_order",
        )
        values = {
            cast(str, name): cast(bytes, part.get_payload(decode=True))
            for name, part in zip(names, parts, strict=True)
        }
        blob = cast(dict[str, str], json.loads(values["model_data_blob"]))
        case = blob["scenario"]
        self.fixture.requests[case].append("part_file")
        self.expect(blob["label"] == "Fixture λ", "model_blob_unicode")
        self.expect(values["thumbnail"] == PREVIEW, "preview_bytes")
        self.expect(
            parts[-1].get_filename() == "preview.png"
            and parts[-1].get_content_type() == "image/png",
            "preview_headers",
        )
        expected = {
            "file_name": "scene.form",
            "file_type": "FORM",
            "machine_type_id": "FORM-4-0",
            "volume_ml": "0.125",
            "unsupported_volume_ml": "0.125",
            "size_width_mm": "5.0262",
            "size_height_mm": "5.0262",
            "size_depth_mm": "5",
        }
        self.expect(
            all(values[key].decode() == text for key, text in expected.items()),
            "multipart_values",
        )
        self.authorization(case)
        if case == "invalid_part":
            self.respond(b"not json")
        elif case == "missing_url":
            self.respond(b"{}")
        elif case == "part_error":
            self.respond(b"{}", 400)
        else:
            reply = {
                "url": f"http://127.0.0.1:{self.fixture.server_port}/storage/{case}"
            }
            if case != "missing_guid":
                reply["guid"] = case + "-λ"
            self.respond(json.dumps(reply).encode(), delay=case == "cancel_part")

    def authorization(self, case: str) -> None:
        self.expect(
            self.headers.get("Authorization")
            == (None if case == "anonymous" else "Bearer fixture-token"),
            "account_authorization",
        )

    def do_PUT(self) -> None:
        case = self.path.removeprefix("/storage/")
        body = self.body()
        if len(body) != int(self.headers.get("Content-Length", "0")):
            return
        self.fixture.requests[case].append("form")
        self.expect(
            self.headers.get("Authorization") is None, "bearer_forwarded_to_storage"
        )
        self.expect(
            self.headers.get("Content-Type") == "application/octet-stream",
            "form_content_type",
        )
        self.expect(body == FORM, "form_stream_bytes")
        self.respond(
            b"", 403 if case == "form_error" else 200, delay=case == "cancel_form"
        )

    def checkout(self, body: bytes) -> None:
        data = cast(dict[str, str], json.loads(body))
        identifier = data.get("part_file_id")
        case = identifier.removesuffix("-λ") if identifier else "missing_guid"
        self.fixture.requests[case].append("checkout")
        self.expect(set(data) == {"part_file_id"}, "checkout_schema")
        self.expect(
            self.headers.get("Content-Type") == "application/json",
            "checkout_content_type",
        )
        self.authorization(case)
        if case == "invalid_checkout":
            self.respond(b"not json")
        elif case == "missing_checkout":
            self.respond(b"{}")
        elif case == "checkout_error":
            self.respond(b"{}", 503)
        else:
            url: str | int = (
                17
                if case == "numeric_checkout"
                else ""
                if case == "empty_checkout"
                else "https://checkout.invalid/local?label=λ"
            )
            self.respond(
                json.dumps({"checkout_url": url}).encode(),
                delay=case == "cancel_checkout",
            )


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with (
        tempfile.TemporaryDirectory(
            prefix="morpfer-manufacturing-upload-"
        ) as directory,
        UploadServer() as server,
    ):
        root = Path(directory)
        form, preview = root / "scene.form", root / "preview.png"
        form.write_bytes(FORM)
        preview.write_bytes(PREVIEW)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            checked(
                subprocess.run(
                    [*command, "--form", str(form), "--preview", str(preview)],
                    env=os.environ
                    | {
                        "PREFORM_ENV_MANUFACTURING_BACKEND_ENDPOINT": f"http://127.0.0.1:{server.server_port}"
                    },
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "manufacturing_upload",
                silent_stderr=True,
            )
        finally:
            server.shutdown()
            thread.join()
        if server.failures:
            raise Failure("manufacturing_upload_fixture_failed", codes=server.failures)
        for case, stages in server.requests.items():
            if case in ("invalid_part", "missing_url", "part_error", "cancel_part"):
                expected = ["part_file"]
            elif case in ("form_error", "cancel_form"):
                expected = ["part_file", "form"]
            elif case == "drop_on_form":
                if stages not in (["part_file"], ["part_file", "form"]):
                    raise Failure(
                        "manufacturing_drop_advanced", scenario=case, stages=stages
                    )
                continue
            elif case == "drop_on_checkout":
                if stages not in (
                    ["part_file", "form"],
                    ["part_file", "form", "checkout"],
                ):
                    raise Failure(
                        "manufacturing_drop_advanced", scenario=case, stages=stages
                    )
                continue
            else:
                expected = ["part_file", "form", "checkout"]
            if stages != expected:
                raise Failure(
                    "manufacturing_upload_sequence",
                    scenario=case,
                    actual=stages,
                    expected=expected,
                )


if __name__ == "__main__":
    run("manufacturing_upload", main)
