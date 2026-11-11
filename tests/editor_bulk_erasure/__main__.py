"""Verify bulk erasure, partial failures and native filesystem error behavior."""

import os
import subprocess
import tempfile
import time
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def readonly_case(
    command: list[str],
    environment: dict[str, str],
    folder: Path,
    barrier: Path,
    ready: Path,
) -> subprocess.CompletedProcess[str]:
    if os.geteuid() == 0:
        raise Failure("permission_fixture_requires_unprivileged_user")
    process = subprocess.Popen(
        command,
        env=environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        deadline = time.monotonic() + 110
        while not barrier.exists() and process.poll() is None:
            if time.monotonic() > deadline:
                raise Failure("permission_fixture_barrier_timeout")
            time.sleep(0.02)
        if not barrier.exists():
            stdout, stderr = process.communicate(timeout=5)
            result = subprocess.CompletedProcess(
                command, process.wait(), stdout, stderr
            )
            checked(result, "editor_bulk_erasure_setup", silent_stderr=True)
            raise Failure("permission_fixture_barrier_missing")
        folder.chmod(0o555)
        ready.write_text("ready")
        stdout, stderr = process.communicate(timeout=120)
        return subprocess.CompletedProcess(command, process.wait(), stdout, stderr)
    finally:
        folder.chmod(0o755)
        if process.poll() is None:
            process.kill()
            process.communicate(timeout=10)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-bulk-") as directory:
        root = Path(directory)
        folder = root / "library λ"
        folder.mkdir()
        barrier, ready = root / "barrier.fps", root / "ready"
        ready.write_text("")
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
            "QML_XHR_ALLOW_FILE_READ": "1",
        }
        for mode in ("erase", "cleanup", "verify"):
            arguments = [
                *command,
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--resources",
                str(args.resources.resolve()),
                "--vendor-library",
                str(args.vendor_library.resolve()),
                "--source-directory",
                folder.as_uri(),
                "--barrier",
                barrier.as_uri(),
                "--ready",
                ready.as_uri(),
                "--mode",
                mode,
            ]
            result = (
                readonly_case(arguments, environment, folder, barrier, ready)
                if mode == "erase"
                else subprocess.run(
                    arguments,
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                )
            )
            checked(result, f"editor_bulk_erasure_{mode}", silent_stderr=True)
            files = [p for p in folder.iterdir() if p.suffix.lower() == ".fps"]
            if mode == "erase" and not files:
                raise Failure("permission_fixture_did_not_preserve_files")
            if mode != "erase" and files:
                raise Failure("erased_profile_file_remains", mode=mode)


if __name__ == "__main__":
    run("editor_bulk_erasure", main)
