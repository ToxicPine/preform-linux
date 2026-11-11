"""Exercise native Sentry against a local collector, including a real fatal signal."""

from __future__ import annotations

import gzip
import json
import os
import queue
import signal
import struct
import subprocess
import tempfile
import threading
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import cast, override

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


class Collector(ThreadingHTTPServer):
    payloads: queue.Queue[bytes]

    def __init__(self) -> None:
        self.payloads = queue.Queue()
        super().__init__(("127.0.0.1", 0), Handler)


class Handler(BaseHTTPRequestHandler):
    def do_POST(self) -> None:
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            chunks = bytearray()
            while size := int(self.rfile.readline().split(b";", 1)[0], 16):
                chunks.extend(self.rfile.read(size))
                if self.rfile.read(2) != b"\r\n":
                    raise ValueError("Invalid chunk terminator")
            while True:
                line = self.rfile.readline()
                if line == b"\r\n":
                    break
                if not line:
                    raise ValueError("Truncated chunk trailers")
            body = bytes(chunks)
        else:
            body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Content-Encoding") == "gzip":
            body = gzip.decompress(body)
        cast(Collector, self.server).payloads.put(body)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    @override
    def log_message(self, format: str, *args: object) -> None:
        pass


def items(payload: bytes) -> list[tuple[dict[str, object], bytes]]:
    _, _, remaining = payload.partition(b"\n")
    result: list[tuple[dict[str, object], bytes]] = []
    while remaining:
        line, separator, remaining = remaining.partition(b"\n")
        if not separator:
            raise ValueError("Truncated envelope header")
        header = cast(dict[str, object], json.loads(line))
        length = header.get("length")
        if not isinstance(length, int) or length < 0 or length > len(remaining):
            raise ValueError("Invalid envelope item length")
        result.append((header, remaining[:length]))
        remaining = remaining[length:]
        if remaining.startswith(b"\n"):
            remaining = remaining[1:]
    return result


def drain(collector: Collector) -> list[tuple[dict[str, object], bytes]]:
    result: list[tuple[dict[str, object], bytes]] = []
    while True:
        try:
            result.extend(items(collector.payloads.get_nowait()))
        except queue.Empty:
            return result


def verify_dump(data: bytes) -> None:
    if len(data) < 32 or data[:4] != b"MDMP":
        raise ValueError("Crash attachment is not a native minidump")
    _, version, count, directory, _, _, _ = struct.unpack_from("<IIIIIIQ", data)
    if version & 0xFFFF != 0xA793 or count == 0 or directory + 12 * count > len(data):
        raise ValueError("Native minidump header is invalid")
    for index in range(count):
        _, size, address = struct.unpack_from("<III", data, directory + 12 * index)
        if address + size > len(data):
            raise ValueError("Native minidump stream is truncated")


def verify_qml(binary: Path, rcc: Path, root: Path, dsn: str) -> None:
    source = root / "dsn.txt"
    source.write_text(dsn + "\n")
    document = ET.Element("RCC")
    group = ET.SubElement(document, "qresource", prefix="/")
    ET.SubElement(group, "file", alias="metadata/crash-reporting-dsn.txt").text = str(
        source
    )
    ET.SubElement(group, "file", alias="metadata/resin-droplet.svg").text = str(
        Path(__file__).with_name("droplet.svg").resolve()
    )
    manifest = root / "test.qrc"
    ET.ElementTree(document).write(manifest, encoding="utf-8")
    resources = root / "test.rcc"
    compiled = subprocess.run(
        [str(rcc.resolve()), "--binary", str(manifest), "-o", str(resources)],
        check=False,
        capture_output=True,
        text=True,
    )
    checked(compiled, "crash-resources")
    for phase in [
        "enabled",
        "invalid",
        "startup",
        "refused",
        "unanswered",
        "unconfigured",
    ]:
        profile = root / phase
        configuration = profile / "config"
        data = profile / "data"
        if phase == "invalid":
            profile.mkdir()
            data.write_text("not a directory")
        if phase in {"startup", "refused", "unconfigured"}:
            settings = configuration / "Morpfer" / "Morpfer.conf"
            settings.parent.mkdir(parents=True)
            diagnostics = "refused" if phase == "refused" else "accepted"
            settings.write_text(
                "[DataCollectionConsent]\n"
                "Analytics\\currentConsentStatus=accepted\n"
                f"Diagnostics\\currentConsentStatus={diagnostics}\n"
            )
        environment = os.environ.copy()
        environment.pop("PREFORM_CRASH_DSN", None)
        environment.update(
            XDG_CONFIG_HOME=str(configuration),
            XDG_DATA_HOME=str(data),
            XDG_CACHE_HOME=str(profile / "cache"),
        )
        if phase != "unconfigured":
            environment["PREFORM_CRASH_DSN"] = dsn
        result = subprocess.run(
            [
                str(binary.resolve()),
                "--resources",
                str(resources),
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--test-phase",
                phase,
            ],
            env=environment,
            check=False,
            capture_output=True,
            text=True,
            timeout=30,
        )
        checked(result, "crash-qml-" + phase)
        captured = list(data.rglob("Crashes")) if data.is_dir() else []
        if bool(captured) != (phase in {"enabled", "startup"}):
            raise Failure(
                "crash_database_consent",
                phase=phase,
                databases=[str(path) for path in captured],
            )


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--qml-binary", type=Path)
    parser.add_argument("--rcc", type=Path)
    args = parser.parse_args()
    if bool(args.qml_binary) != bool(args.rcc):
        parser.error("--qml-binary and --rcc must be provided together")
    with tempfile.TemporaryDirectory(prefix="preform-crashes-") as directory:
        root = Path(directory)
        with Collector() as collector:
            thread = threading.Thread(target=collector.serve_forever, daemon=True)
            thread.start()
            try:

                def run(mode: str, database: Path, expected: int = 0) -> None:
                    # Keep unrelated credentials out of the crash test's memory.
                    environment = {
                        "PATH": os.environ["PATH"],
                        "PREFORM_PROBE_MODE": mode,
                        "PREFORM_PROBE_DATABASE": str(database),
                        "PREFORM_PROBE_DSN": f"http://0123456789abcdef0123456789abcdef@127.0.0.1:{collector.server_port}/1",
                    }
                    result = subprocess.run(
                        [str(args.binary.resolve())],
                        env=environment,
                        check=False,
                        capture_output=True,
                        text=True,
                        errors="replace",
                        timeout=30,
                    )
                    checked(result, "crash-" + mode, expected_exit=expected)

                run("event", root / "normal")
                sent = drain(collector)
                events = [
                    cast(dict[str, object], json.loads(data))
                    for header, data in sent
                    if header.get("type") == "event"
                ]
                if len(events) != 1:
                    raise Failure("synthetic_event_count", count=len(events))
                event = events[0]
                if event.get("release") != "preform-linux-tests@1":
                    raise Failure("release_metadata", actual=event.get("release"))
                tags = cast(dict[str, object], event.get("tags", {}))
                if tags.get("preform.upstream_version") != "test-upstream":
                    raise Failure(
                        "upstream_metadata", actual=tags.get("preform.upstream_version")
                    )
                breadcrumbs = event.get("breadcrumbs", [])
                if isinstance(breadcrumbs, dict):
                    breadcrumbs = breadcrumbs.get("values", [])
                if not any(
                    crumb.get("category") == "qt"
                    and crumb.get("message") == "synthetic Qt warning"
                    for crumb in cast(list[dict[str, object]], breadcrumbs)
                ):
                    raise Failure("qt_breadcrumb_missing")

                run("disabled", root / "normal")
                if drain(collector):
                    raise Failure("revoked_reporting_sent_envelope")
                blocked = root / "blocked"
                blocked.write_text("not a directory")
                run("invalid", blocked)
                if drain(collector):
                    raise Failure("failed_initialization_sent_envelope")

                run("crash", root / "fatal", -signal.SIGSEGV)
                run("recover", root / "fatal")
                recovered = drain(collector)
                dumps = [
                    data
                    for header, data in recovered
                    if header.get("attachment_type") == "event.minidump"
                ]
                if not dumps:
                    raise Failure("native_minidump_missing")
                for dump in dumps:
                    verify_dump(dump)
                if args.qml_binary:
                    verify_qml(
                        args.qml_binary,
                        args.rcc,
                        root,
                        f"http://0123456789abcdef0123456789abcdef@127.0.0.1:{collector.server_port}/1",
                    )
                    if drain(collector):
                        raise Failure("qml_consent_change_sent_telemetry")
            finally:
                collector.shutdown()
                thread.join(timeout=5)


if __name__ == "__main__":
    run_case("crash_reporting", main)
