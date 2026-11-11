"""Verify release metadata and launch an AppImage in an isolated profile."""

from __future__ import annotations

import hashlib
import os
import subprocess
import tempfile
from pathlib import Path

from elftools.common.exceptions import ELFError

from tests.support import Failure, Parser
from tests.support import run as run_case
from tools.appimage_metadata import metadata


def require(condition: bool, code: str, **details: object) -> None:
    if not condition:
        raise Failure(code, **details)


def digest(path: Path, algorithm: str) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, algorithm).hexdigest()


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--update-information", required=True)
    parser.add_argument("--download-url", required=True)
    parser.add_argument("--smoke-qml", type=Path)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--diagnostics", type=Path, required=True)
    args = parser.parse_args()
    image = args.image.resolve()
    command = [str(image)]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    args.diagnostics.mkdir(parents=True, exist_ok=True)
    with image.open("rb") as stream:
        try:
            info, _, _ = metadata(stream)
        except ELFError:
            raise Failure("invalid_elf_metadata") from None
    require(info["has_squashfs"], "squashfs_missing")
    require(
        info["update_information"] == args.update_information,
        "update_information_mismatch",
        actual=info["update_information"],
        expected=args.update_information,
    )
    with image.with_suffix(image.suffix + ".zsync").open("rb") as stream:
        header = stream.read(65536).partition(b"\n\n")[0].decode()
    control = dict(line.split(": ", 1) for line in header.splitlines())
    require(
        control.get("Filename") == image.name,
        "zsync_filename_mismatch",
        actual=control.get("Filename"),
    )
    require(
        control.get("URL") == args.download_url,
        "zsync_url_mismatch",
        actual=control.get("URL"),
        expected=args.download_url,
    )
    require(control.get("Length") == str(image.stat().st_size), "zsync_length_mismatch")
    require(control.get("SHA-1") == digest(image, "sha1"), "zsync_digest_mismatch")
    manifest = {
        filename: checksum
        for checksum, filename in (
            line.split("  ", 1)
            for line in (image.parent / "SHA256SUMS").read_text().splitlines()
        )
    }
    for path in (image, image.with_suffix(image.suffix + ".zsync")):
        require(
            manifest.get(path.name) == digest(path, "sha256"),
            "release_digest_mismatch",
            file=path.name,
        )

    def run(step: str, arguments: list[str], environment: dict[str, str]) -> bytes:
        result = subprocess.run(
            [*command, *arguments],
            env=environment,
            capture_output=True,
            timeout=120,
            check=False,
        )
        stdout = args.diagnostics / f"{step}.stdout"
        stderr = args.diagnostics / f"{step}.stderr"
        stdout.write_bytes(result.stdout)
        stderr.write_bytes(result.stderr)
        require(
            result.returncode == 0,
            "image_process_failed",
            step=step,
            exit_code=result.returncode,
            stdout=str(stdout),
            stderr=str(stderr),
        )
        return result.stdout

    require(
        run("runtime_metadata", ["--appimage-updateinformation"], os.environ.copy())
        .decode()
        .strip()
        == args.update_information,
        "runtime_update_information_mismatch",
    )
    if args.smoke_qml is not None:
        with tempfile.TemporaryDirectory(prefix="preform-appimage-") as directory:
            root = Path(directory)
            environment = os.environ | {
                "APPIMAGE_EXTRACT_AND_RUN": "1",
                "QT_QPA_PLATFORM": "offscreen",
                "PREFORM_CRASH_DSN": "",
                "XDG_CONFIG_HOME": str(root / "config"),
                "XDG_DATA_HOME": str(root / "data"),
                "XDG_CACHE_HOME": str(root / "cache"),
            }
            require(
                run(
                    "native_services",
                    ["--qml", args.smoke_qml.resolve().as_uri()],
                    environment,
                )
                == b"",
                "unexpected_stdout",
                step="native_services",
            )


if __name__ == "__main__":
    run_case("appimage", main)
