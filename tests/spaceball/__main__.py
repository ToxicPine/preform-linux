"""Verify real spacenav input and the SDK's native Spaceball event manager."""

from __future__ import annotations

import json
import math
import os
import socket
import struct
import subprocess
import tempfile
from pathlib import Path
from typing import BinaryIO

from tests.support import Failure, Parser, checked, run


def receive(stream: BinaryIO, kind: str, observed: set[str]) -> dict[str, object]:
    for _ in range(128):
        line = stream.readline()
        if not line:
            raise Failure("control_disconnected", expected=kind)
        value = json.loads(line)
        if not isinstance(value, dict) or not isinstance(value.get("kind"), str):
            raise Failure("invalid_control_message")
        observed.add(value["kind"])
        if value["kind"] == kind:
            return value
    raise Failure("missing_event", expected=kind)


def expected_rotation(axes: tuple[int, ...]) -> list[float]:
    # Independent quaternion composition for Rx * Ry * Rz, rather than the
    # driver's matrix construction and Qt's matrix-to-quaternion conversion.
    x, y, z = (axes[3] * 0.0001, axes[5] * 0.0001, -axes[4] * 0.0001)
    cx, cy, cz = math.cos(x), math.cos(y), math.cos(z)
    sx, sy, sz = math.sin(x), math.sin(y), math.sin(z)
    return [
        cx * cy * cz - sx * sy * sz,
        sx * cy * cz + cx * sy * sz,
        cx * sy * cz - sx * cy * sz,
        cx * cy * sz + sx * sy * cz,
    ]


def exact(connection: socket.socket, length: int) -> bytes:
    result = bytearray()
    while len(result) < length:
        chunk = connection.recv(length - len(result))
        if not chunk:
            raise Failure("daemon_disconnected")
        result.extend(chunk)
    return bytes(result)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--reader-url")
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").resolve().as_uri(),
        "--quit-after-ms",
        "10000",
    ]
    # Unix socket paths must fit sockaddr_un, even with a long build TMPDIR.
    with tempfile.TemporaryDirectory(prefix="pf-spnav-", dir="/tmp") as directory:
        root = Path(directory)
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "SPNAV_SOCKET": str(root / "spnav.sock"),
            "PREFORM_TEST_SPACEBALL_CONTROL": str(root / "control.sock"),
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
        }
        for connected in (False, True):
            with (
                socket.socket(socket.AF_UNIX) as control,
                socket.socket(socket.AF_UNIX) as daemon,
            ):
                control.bind(environment["PREFORM_TEST_SPACEBALL_CONTROL"])
                control.listen(1)
                control.settimeout(90)
                if connected:
                    daemon.bind(environment["SPNAV_SOCKET"])
                    daemon.listen(1)
                    daemon.settimeout(90)
                with (
                    tempfile.TemporaryFile(mode="w+") as stdout,
                    tempfile.TemporaryFile(mode="w+") as stderr,
                ):
                    process = subprocess.Popen(
                        command,
                        env=environment,
                        stdout=stdout,
                        stderr=stderr,
                        text=True,
                    )
                    try:
                        if connected:
                            peer, _ = daemon.accept()
                            peer.settimeout(10)
                            if struct.unpack("=I", exact(peer, 4))[0] != 0x7FAA5501:
                                raise Failure("protocol_negotiation")
                            # Exercise the original version-zero event protocol.
                            peer.sendall(struct.pack("=I", 0x7FAA5500))
                        else:
                            peer = None
                        channel, _ = control.accept()
                        with channel, channel.makefile("rb") as stream:
                            channel.settimeout(15)
                            observed: set[str] = set()
                            if (
                                receive(stream, "ready", observed).get("supported")
                                != connected
                            ):
                                raise Failure(
                                    "driver_availability", connected=connected
                                )
                            if peer:
                                with peer:
                                    for axes in (
                                        (1, 2, 3, 0, 0, 0),
                                        (0, 0, 0, 500, 0, 0),
                                        (0, 0, 0, 0, 500, 0),
                                        (0, 0, 0, 0, 0, 500),
                                        (14, -20, 31, 213, -411, 177),
                                        (0, 0, 0, -32768, 32767, -32768),
                                    ):
                                        peer.sendall(struct.pack("=8i", 0, *axes, 8))
                                        motion = receive(stream, "motion", observed)
                                        rotation, translation = (
                                            motion.get("rotation"),
                                            motion.get("translation"),
                                        )
                                        expected = expected_rotation(axes)
                                        if not isinstance(
                                            rotation, list
                                        ) or not isinstance(translation, list):
                                            raise Failure("invalid_motion")
                                        error = min(
                                            max(
                                                abs(a - b)
                                                for a, b in zip(
                                                    rotation, expected, strict=True
                                                )
                                            ),
                                            max(
                                                abs(a + b)
                                                for a, b in zip(
                                                    rotation, expected, strict=True
                                                )
                                            ),
                                        )
                                        if error > 0.000002 or any(
                                            abs(a - b) > 0.000002
                                            for a, b in zip(
                                                translation,
                                                (
                                                    axes[0] * 0.04,
                                                    axes[2] * 0.04,
                                                    axes[1] * -0.04,
                                                ),
                                                strict=True,
                                            )
                                        ):
                                            raise Failure(
                                                "motion_mapping",
                                                axes=axes,
                                                rotation=rotation,
                                                translation=translation,
                                            )
                                    peer.sendall(struct.pack("=8i", *([0] * 8)))
                                    receive(stream, "stop", observed)
                                    for event, button, expected_mask in (
                                        (1, 0, 1),
                                        (1, 31, 0x80000001),
                                        (2, 0, 0x80000000),
                                    ):
                                        peer.sendall(
                                            struct.pack(
                                                "=8i", event, button, 0, 0, 0, 0, 0, 0
                                            )
                                        )
                                        if (
                                            receive(stream, "button", observed).get(
                                                "mask"
                                            )
                                            != expected_mask
                                        ):
                                            raise Failure(
                                                "button_mapping",
                                                button=button,
                                                expected=expected_mask,
                                            )
                                    peer.shutdown(socket.SHUT_RDWR)
                                    receive(stream, "stop", observed)
                                    if (
                                        receive(stream, "button", observed).get("mask")
                                        != 0
                                    ):
                                        raise Failure("disconnect_releases_buttons")
                                if "transform" not in observed:
                                    raise Failure("sdk_transform_missing")
                        process.wait(timeout=30)
                    finally:
                        if process.poll() is None:
                            process.kill()
                        process.wait()
                    stdout.seek(0)
                    stderr.seek(0)
                    checked(
                        subprocess.CompletedProcess(
                            command, process.returncode, stdout.read(), stderr.read()
                        ),
                        "spaceball_connected" if connected else "spaceball_unavailable",
                    )
                Path(environment["PREFORM_TEST_SPACEBALL_CONTROL"]).unlink()


if __name__ == "__main__":
    run("spaceball", main)
