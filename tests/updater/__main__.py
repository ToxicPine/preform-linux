"""Exercise updater opt-in, subprocess failures, retry, and native replacement."""

from __future__ import annotations

import functools
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from tests.support import Failure, Parser
from tests.support import run as run_case


def require(condition: bool, code: str, **details: object) -> None:
    if not condition:
        raise Failure(code, **details)


class Handler(SimpleHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_GET(self) -> None:
        ranges = self.headers.get("Range")
        if ranges is None:
            super().do_GET()
            return
        path = Path(self.translate_path(self.path))
        size = path.stat().st_size
        parts: list[tuple[int, int, bytes]] = []
        with path.open("rb") as stream:
            for item in ranges.removeprefix("bytes=").split(","):
                first, last = item.strip().split("-", 1)
                start = int(first)
                end = min(int(last) if last else size - 1, size - 1)
                require(0 <= start <= end, "invalid_http_range")
                stream.seek(start)
                parts.append((start, end, stream.read(end - start + 1)))
        self.send_response(206)
        if len(parts) == 1:
            start, end, body = parts[0]
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        else:
            boundary = "preform-zsync-range"
            self.send_header(
                "Content-Type", f"multipart/byteranges; boundary={boundary}"
            )
            body = (
                b"".join(
                    (
                        f"--{boundary}\r\nContent-Type: application/octet-stream\r\n"
                        f"Content-Range: bytes {start}-{end}/{size}\r\n\r\n"
                    ).encode()
                    + data
                    + b"\r\n"
                    for start, end, data in parts
                )
                + f"--{boundary}--\r\n".encode()
            )
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
        self.wfile.write(body)


class Server(ThreadingHTTPServer):
    errors: list[str]

    def handle_error(self, request: object, client_address: object) -> None:
        error = sys.exception()
        if not isinstance(error, (BrokenPipeError, ConnectionResetError)):
            self.errors.append(type(error).__name__)


def digest(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--disabled-binary", type=Path, required=True)
    parser.add_argument("--release-repository", default="ToxicPine/preform-linux")
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--vendor-library", type=Path)
    parser.add_argument("--diagnostics", type=Path, required=True)
    parser.add_argument("--native-tool", type=Path)
    parser.add_argument("--old-image", type=Path)
    parser.add_argument("--new-image", type=Path)
    args = parser.parse_args()
    require(
        all((args.native_tool, args.old_image, args.new_image))
        or not any((args.native_tool, args.old_image, args.new_image)),
        "incomplete_native_arguments",
    )
    args.diagnostics.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="preform-updater-") as directory:
        root = Path(directory)
        image = root / "installed.AppImage"
        image.write_bytes(b"fixture")
        image.chmod(0o755)
        plan = root / "plan.json"
        record = root / "invocations.jsonl"
        environment = os.environ | {
            "APPIMAGE": str(image),
            "PREFORM_TEST_UPDATER_RECORD": str(record),
            "PREFORM_TEST_UPDATER_PLAN": str(plan),
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
        }
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")
        environment.pop("MORPFER_RELAUNCH_STATUS", None)

        def run(
            mode: str, binary: Path, env: dict[str, str], expected_exit: int = 0
        ) -> None:
            fixture = "quit.qml" if mode.startswith("quit-") else "main.qml"
            command = [str(binary.resolve())]
            if args.runner is not None:
                command.insert(0, str(args.runner.resolve()))
            if args.vendor_library is not None:
                command.extend(["--vendor-library", str(args.vendor_library.resolve())])
            result = subprocess.run(
                [
                    *command,
                    "--resources",
                    str(args.resources.resolve()),
                    "--qml",
                    Path(__file__).with_name(fixture).as_uri(),
                    "--test-mode",
                    mode,
                    "--test-release-url",
                    f"https://github.com/{args.release_repository}/releases/latest",
                ],
                env=env,
                capture_output=True,
                timeout=90,
                check=False,
            )
            stdout = args.diagnostics / f"{mode}.stdout"
            stderr = args.diagnostics / f"{mode}.stderr"
            stdout.write_bytes(result.stdout)
            stderr.write_bytes(result.stderr)
            require(
                result.returncode == expected_exit,
                "application_failed",
                mode=mode,
                exit_code=result.returncode,
                stdout=str(stdout),
                stderr=str(stderr),
            )
            require(
                not result.stdout, "unexpected_stdout", mode=mode, stdout=str(stdout)
            )

        plan.write_text("[]")
        run("disabled", args.disabled_binary, environment)
        require(not record.exists(), "disabled_spawned_helper")
        steps = [
            ("--check-for-update", 0),
            ("--check-for-update", 7),
            ("--check-for-update", 1),
            ("--overwrite", 6),
            ("--check-for-update", 1),
            ("--overwrite", 0),
        ]
        plan.write_text(
            json.dumps([{"operation": op, "exit_code": code} for op, code in steps])
        )
        run("manual", args.binary, environment)
        require(json.loads(plan.read_text()) == [], "manual_plan_incomplete")
        records = [json.loads(line) for line in record.read_text().splitlines()]
        require(
            records == [{"arguments": [op, str(image)]} for op, _ in steps],
            "manual_invocations_mismatch",
            invocations=records,
        )
        run("restored", args.binary, environment)
        require(
            len(record.read_text().splitlines()) == len(steps), "restore_spawned_helper"
        )
        plan.write_text(
            json.dumps(
                [
                    {"operation": "--check-for-update", "exit_code": 1},
                    {"operation": "--overwrite", "exit_code": 0},
                ]
            )
        )
        record.unlink()
        run(
            "auto",
            args.binary,
            environment | {"XDG_CONFIG_HOME": str(root / "auto-config")},
        )
        require(json.loads(plan.read_text()) == [], "automatic_plan_incomplete")
        require(
            len(record.read_text().splitlines()) == 2, "automatic_invocations_mismatch"
        )
        shutil.copy2(Path(__file__).with_name("relaunch.py"), image)
        image.chmod(0o755)
        restarted = root / "image-started"
        # A package launcher restarts its image after this status.
        launcher = {"MORPFER_RELAUNCH_STATUS": "75"}
        for mode in ("quit-cancel", "quit-relaunch"):
            plan.write_text(
                json.dumps(
                    [
                        {"operation": "--check-for-update", "exit_code": 1},
                        {"operation": "--overwrite", "exit_code": 0},
                    ]
                )
            )
            run(
                mode,
                args.binary,
                environment
                | launcher
                | {
                    "XDG_CONFIG_HOME": str(root / "quit-config"),
                    "PREFORM_TEST_RELAUNCH_RECORD": str(restarted),
                },
                75 if mode == "quit-relaunch" else 0,
            )
            require(
                json.loads(plan.read_text()) == [], "quit_plan_incomplete", mode=mode
            )
            # The replaced image belongs to the launcher, after this process.
            require(not restarted.exists(), "application_started_image", mode=mode)
        if args.native_tool is None:
            return
        shutil.copy2(args.old_image, image)
        shutil.copy2(args.new_image, root / "next.AppImage")
        server = Server(
            ("127.0.0.1", 0), functools.partial(Handler, directory=directory)
        )
        server.errors = []
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            base = f"http://127.0.0.1:{server.server_port}"
            header, body = (
                args.new_image.with_suffix(args.new_image.suffix + ".zsync")
                .read_bytes()
                .split(b"\n\n", 1)
            )
            fields = [
                "URL: " + base + "/next.AppImage" if line.startswith("URL:") else line
                for line in header.decode().splitlines()
            ]
            (root / "next.zsync").write_bytes(
                "\n".join(fields).encode() + b"\n\n" + body
            )
            record.unlink()
            run(
                "real",
                args.binary,
                environment
                | {
                    "XDG_CONFIG_HOME": str(root / "real-config"),
                    "PREFORM_TEST_UPDATER_URL": base + "/next.zsync",
                    "PREFORM_TEST_UPDATER_TOOL": str(args.native_tool.resolve()),
                },
            )
            require(
                digest(image) == digest(args.new_image), "native_replacement_mismatch"
            )
            require(
                len(record.read_text().splitlines()) == 2, "native_invocations_mismatch"
            )
            require(not server.errors, "http_server_failed", errors=server.errors)
        finally:
            server.shutdown()
            server.server_close()
            worker.join(timeout=5)


if __name__ == "__main__":
    run_case("updater", main)
