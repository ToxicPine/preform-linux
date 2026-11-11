"""Open the original window and import CAD through its in-process SDK server."""

from __future__ import annotations

import json
import os
import shutil
import socket
import subprocess
import tempfile
import time
from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path
from typing import cast
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from tests.support import Failure, Parser, run


def post(port: int, route: str, body: dict[str, object]) -> dict[str, object]:
    request = Request(
        f"http://127.0.0.1:{port}/v1/{route}/",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urlopen(request, timeout=90) as response:
            return cast(dict[str, object], json.load(response))
    except HTTPError as failure:
        raise Failure("http_status", route=route, status=failure.code) from None
    except URLError as failure:
        raise Failure(
            "http_transport", route=route, type=type(failure.reason).__name__
        ) from None


@contextmanager
def display(
    root: Path, headless: bool, environment: dict[str, str]
) -> Generator[dict[str, str]]:
    if not headless:
        yield environment
        return
    # Unix socket paths are limited to 108 bytes, independently of log paths.
    with (
        tempfile.TemporaryDirectory(prefix="morpfer-wayland-", dir="/tmp") as directory,
        (root / "weston.stdout").open("wb") as stdout,
        (root / "weston.stderr").open("wb") as stderr,
    ):
        runtime = Path(directory)
        environment = environment | {
            "XDG_RUNTIME_DIR": str(runtime),
            "WAYLAND_DISPLAY": "morpfer-test",
            "QT_QPA_PLATFORM": "wayland",
            "LIBGL_ALWAYS_SOFTWARE": "1",
            "QSG_RHI_BACKEND": "opengl",
            "QT_QUICK_BACKEND": "rhi",
        }
        environment.pop("DISPLAY", None)
        compositor = subprocess.Popen(
            [
                "weston",
                "--backend=headless",
                "--renderer=pixman",
                "--socket=morpfer-test",
                "--shell=desktop",
                "--no-config",
                "--width=1920",
                "--height=1080",
                f"--log={root / 'weston.log'}",
            ],
            env=environment,
            stdout=stdout,
            stderr=stderr,
        )
        try:
            deadline = time.monotonic() + 30
            while not (runtime / "morpfer-test").exists():
                if compositor.poll() is not None or time.monotonic() > deadline:
                    raise Failure("compositor_unavailable", diagnostics=str(root))
                time.sleep(0.1)
            yield environment
        finally:
            running = compositor.poll() is None
            if running:
                compositor.terminate()
            status = compositor.wait(timeout=10)
            if not running:
                raise Failure(
                    "compositor_exited", exit_code=status, diagnostics=str(root)
                )


def main() -> None:
    parser = Parser(description=__doc__)
    package = parser.add_mutually_exclusive_group(required=True)
    package.add_argument("--binary", type=Path)
    package.add_argument("--appimage", type=Path)
    package.add_argument("--flatpak-app")
    parser.add_argument("--flatpak-client", type=Path, default=Path("flatpak"))
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path)
    parser.add_argument("--vendor-library", type=Path)
    parser.add_argument("--diagnostics", type=Path)
    parser.add_argument("--duration-ms", type=int, default=120000)
    parser.add_argument("--headless", action="store_true")
    args = parser.parse_args()
    if args.duration_ms <= 0:
        raise Failure("invalid_duration")
    # Flatpak's home permission also makes these isolated profiles available
    # inside its sandbox. Never replace the real HOME or alter its settings.
    root = args.diagnostics or Path(
        tempfile.mkdtemp(prefix="morpfer-desktop-", dir=Path.home())
    )
    root = root.resolve()
    root.mkdir(parents=True, exist_ok=True)
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    profile = {
        f"XDG_{name}_HOME": str(root / name.lower())
        for name in ("CONFIG", "DATA", "CACHE")
    }
    settings = root / "config/Morpfer/Morpfer.conf"
    settings.parent.mkdir(parents=True, exist_ok=True)
    settings.write_text(
        "[UiPreferencesRegistry]\nembeddedServerAutoStart=false\n"
        f"embeddedServerPort={port}\nloginScreenOnStart=false\n"
    )
    environment = os.environ | {
        "DISABLE_PREFORMSERVER_TELEMETRY": "1",
        "PREFORM_CRASH_DSN": "",
    }
    if (
        args.headless
        and not args.flatpak_app
        and (mesa := environment.get("PREFORM_TEST_MESA"))
    ):
        environment["LIBGL_DRIVERS_PATH"] = mesa + "/lib/dri"
        environment["__EGL_VENDOR_LIBRARY_FILENAMES"] = (
            mesa + "/share/glvnd/egl_vendor.d/50_mesa.json"
        )
    if args.flatpak_app:
        environment.pop("GIO_EXTRA_MODULES", None)
        command = [
            str(args.flatpak_client),
            "run",
            *[f"--env={key}={value}" for key, value in profile.items()],
            "--env=PREFORM_CRASH_DSN=",
            "--env=DISABLE_PREFORMSERVER_TELEMETRY=1",
            args.flatpak_app,
        ]
    else:
        environment |= profile
        executable = args.binary or args.appimage
        if args.binary and args.vendor_library:
            # The CAD SDK resolves HOOPS beside the executable. Own both the
            # copied executable and its runtime link within this test case.
            binary = root / "bin/preform-linux"
            binary.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(executable.resolve(), binary)
            hoops = binary.parent / "hoops"
            if not hoops.is_symlink():
                hoops.symlink_to(
                    args.vendor_library.resolve().parent / "hoops",
                    target_is_directory=True,
                )
            executable = binary
        command = [str(executable.resolve())]
        if args.runner:
            command.insert(0, str(args.runner.resolve()))
        if args.appimage:
            environment["APPIMAGE_EXTRACT_AND_RUN"] = "1"
    if args.flatpak_app or args.appimage:
        for key in (
            "LD_LIBRARY_PATH",
            "QT_PLUGIN_PATH",
            "QT_QPA_PLATFORM_PLUGIN_PATH",
            "QML_IMPORT_PATH",
            "QML2_IMPORT_PATH",
            "QTWEBENGINEPROCESS_PATH",
        ):
            environment.pop(key, None)
    for option, value in (
        ("--resources", args.resources),
        ("--vendor-library", args.vendor_library),
    ):
        if value:
            command.extend((option, str(value.resolve())))
    command.extend(
        (
            "--qml",
            Path(__file__).with_name("main.qml").resolve().as_uri(),
            "--test-port",
            str(port),
            "--quit-after-ms",
            str(args.duration_ms),
        )
    )
    started = time.monotonic()
    result: dict[str, object] = {"port": port, "listening": False}
    try:
        with (
            display(root, args.headless, environment) as environment,
            (root / "stdout").open("wb") as stdout,
            (root / "stderr").open("wb") as stderr,
        ):
            child = subprocess.Popen(
                command, env=environment, stdout=stdout, stderr=stderr
            )
            try:
                deadline = started + min(90, args.duration_ms / 1000)
                while time.monotonic() < deadline and child.poll() is None:
                    try:
                        with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                            result["listening"] = True
                        break
                    except OSError:
                        time.sleep(0.2)
                if not result["listening"]:
                    raise Failure("desktop_server_unavailable")
                scene = post(
                    port,
                    "scene/create",
                    {
                        "machine_type": "FORM-4-0",
                        "material_code": "FLGPBK05",
                        "layer_thickness_mm": 0.1,
                    },
                )["scene_id"]
                post(
                    port,
                    "scene/model/import",
                    {
                        "scene_id": scene,
                        "file": str(Path(__file__).with_name("source.step").resolve()),
                        "name": "CAD sphere",
                    },
                )
                result["models"] = len(
                    cast(
                        list[object],
                        post(port, "scene/model/list", {"scene_id": scene})["models"],
                    )
                )
                result["exit_code"] = child.wait(timeout=args.duration_ms / 1000 + 60)
                if result["models"] != 1 or result["exit_code"] != 0:
                    raise Failure("desktop_import_failed")
            finally:
                if child.poll() is None:
                    child.terminate()
                    child.wait(timeout=15)
    except Failure as failure:
        failure.details["diagnostics"] = str(root)
        raise
    finally:
        result["seconds"] = time.monotonic() - started
        (root / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    if args.diagnostics is None:
        shutil.rmtree(root)


if __name__ == "__main__":
    run("desktop", main)
