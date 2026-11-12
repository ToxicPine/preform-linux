"""Verify Flatpak relocation preserves ELF layout and unrelated upstream bytes."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from elftools.elf.elffile import ELFFile

from tests.support import Failure, Parser, checked, run


def interpreter(path: Path) -> str:
    with path.open("rb") as stream:
        for segment in ELFFile(stream).iter_segments():
            if segment["p_type"] == "PT_INTERP":
                return segment.get_interp_name()
    raise Failure("elf_interpreter_missing")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--elf", type=Path, required=True)
    args = parser.parse_args()
    project = Path(__file__).parents[2]
    relocator = project / "nix/flatpak/relocate.py"
    environment = os.environ | {"PYTHONPATH": str(project / "tools")}
    command = [sys.executable, str(relocator)]
    with tempfile.TemporaryDirectory(prefix="morpfer-flatpak-") as directory:
        root = Path(directory)
        store = root / "store"
        store.mkdir()
        executable = store / "executable"
        shutil.copy2(args.elf, executable)
        executable.chmod(executable.stat().st_mode | 0o200)
        original_size = executable.stat().st_size
        original_interpreter = interpreter(executable)
        if not original_interpreter.startswith("/nix/store/"):
            raise Failure("fixture_interpreter_not_in_store")
        untouched = b"\x00upstream SDK layout\xff\x01"
        (store / "upstream.so").write_bytes(untouched)
        (store / "empty").touch()
        nested = store / "nested"
        nested.mkdir()
        (nested / "absolute").symlink_to("/nix/store/dependency/lib/library.so")
        (nested / "relative").symlink_to("../upstream.so")
        checked(
            subprocess.run(
                [*command, str(store)],
                env=environment,
                check=False,
                capture_output=True,
                text=True,
            ),
            "relocation",
            silent_stderr=True,
        )
        if (
            not interpreter(executable).startswith("/app/store/")
            or executable.stat().st_size != original_size
            or not os.access(executable, os.X_OK)
        ):
            raise Failure("elf_layout_not_preserved")
        if (store / "upstream.so").read_bytes() != untouched:
            raise Failure("upstream_bytes_changed")
        if (
            os.readlink(nested / "absolute") != "/app/store/dependency/lib/library.so"
            or os.readlink(nested / "relative") != "../upstream.so"
        ):
            raise Failure("symlink_relocation_failed")
        failure = subprocess.run(
            [*command, str(root / "missing")],
            env=environment,
            check=False,
            capture_output=True,
            text=True,
        )
        diagnostic = checked(failure, "missing_directory", expected_exit=1)
        if json.loads(diagnostic) != {
            "event": "flatpak_error",
            "code": "invalid_store_directory",
        }:
            raise Failure("invalid_failure_diagnostic")


if __name__ == "__main__":
    run("flatpak", main)
