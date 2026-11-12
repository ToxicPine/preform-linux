"""Require structured CLI failures without stdout, usage prose or tracebacks."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from tests.support import Failure, run


def check(script: Path, arguments: list[str], expected_code: str | None = None) -> None:
    child = subprocess.run(
        [sys.executable, str(script), *arguments],
        env=os.environ
        | {"PYTHONPATH": str(Path(__file__).resolve().parents[2] / "tools")},
        check=False,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if child.returncode != 1 or child.stdout or len(child.stderr.splitlines()) != 1:
        raise Failure(
            "tool_failure_output", tool=script.stem, exit_code=child.returncode
        )
    diagnostic = json.loads(child.stderr)
    code = diagnostic.get("code", "")
    if not re.fullmatch(r"[a-z][a-z0-9_]*", code) or (
        expected_code and code != expected_code
    ):
        raise Failure("tool_failure_code", tool=script.stem, observed_code=code)
    if diagnostic.get("event") not in {
        "tool_failure",
        "appimage_error",
        "flatpak_error",
    }:
        raise Failure("tool_failure_event", tool=script.stem)


def main() -> None:
    tools = Path(__file__).resolve().parents[2] / "tools"
    entrypoints = sorted(
        path
        for path in tools.glob("*.py")
        if 'if __name__ == "__main__":' in path.read_text()
    )
    for script in entrypoints:
        check(script, [], "invalid_arguments")
    relocator = tools.parent / "nix/flatpak/relocate.py"
    check(relocator, [], "invalid_arguments")
    with tempfile.TemporaryDirectory(prefix="morpfer-tool-diagnostics-") as directory:
        root = Path(directory)
        invalid = root / "invalid"
        invalid.write_bytes(b"unsupported input\0")
        output = str(root / "output")
        for name in (
            "recover_qt",
            "native_contracts",
            "macho_contracts",
            "make_loadable",
            "extract_icon",
            "extract_ui_assets",
            "extract_onboarding",
        ):
            check(tools / (name + ".py"), [str(invalid), output])
        check(
            tools / "unpack_server.py", [str(root / "missing"), output], "file_io_error"
        )
        check(tools / "appimage_metadata.py", ["inspect", str(invalid)])
        check(
            relocator,
            [str(root / "missing")],
            "invalid_store_directory",
        )


if __name__ == "__main__":
    run("tool_diagnostics", main)
