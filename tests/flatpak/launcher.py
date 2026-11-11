"""Verify launcher argument boundaries, exit status and the restart request."""

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NoReturn


def fail(code: str) -> NoReturn:
    json.dump(
        {"event": "test_failure", "case": "flatpak_launcher", "code": code}, sys.stderr
    )
    sys.stderr.write("\n")
    raise SystemExit(1)


def require(condition: bool, code: str) -> None:
    if not condition:
        fail(code)


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> NoReturn:
        fail("invalid_arguments")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("launcher", type=Path)
    parser.add_argument("--shell", required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="flatpak launcher ") as directory:
        root = Path(directory)
        starts = root / "starts.jsonl"
        program = root / "program"
        # Each start records what it was given; only the first is the desktop.
        program.write_text(
            f"#!{sys.executable}\n"
            "import json, os, sys\n"
            "from pathlib import Path\n"
            "starts = Path(os.environ['STARTS'])\n"
            "desktop = not starts.exists()\n"
            "with starts.open('a') as output:\n"
            "    json.dump({'arguments': sys.argv[1:], 'offer':"
            " os.environ.get('MORPFER_RELAUNCH_STATUS')}, output)\n"
            "    output.write('\\n')\n"
            "sys.exit(int(os.environ['DESKTOP_STATUS' if desktop else"
            " 'RESTART_STATUS']))\n"
        )
        program.chmod(0o755)
        launcher = root / "launcher"
        launcher.write_text(
            args.launcher.read_text().replace("@program@", f"'{program}'")
        )
        arguments = ["", "two words", "a\nb", "'\"$()\\*;", "日本語", "--", "-x"]
        for desktop_status, restart_status in ((0, 0), (73, 0), (75, 0), (75, 41)):
            result = subprocess.run(
                [args.shell, str(launcher), *arguments],
                env=os.environ
                | {
                    "STARTS": str(starts),
                    "DESKTOP_STATUS": str(desktop_status),
                    "RESTART_STATUS": str(restart_status),
                    # The launcher alone offers its sandbox a restart.
                    "MORPFER_RELAUNCH_STATUS": "1",
                },
                capture_output=True,
                check=False,
            )
            restarts = desktop_status == 75
            require(
                result.returncode == (restart_status if restarts else desktop_status),
                "exit_status_mismatch",
            )
            require(not result.stdout and not result.stderr, "unexpected_output")
            observed = [json.loads(line) for line in starts.read_text().splitlines()]
            starts.unlink()
            expected = [{"arguments": arguments, "offer": "75"}]
            if restarts:
                # The request runs after the desktop has exited. The launcher
                # offers it nothing: the inherited value stays as it was.
                expected.append(
                    {
                        "arguments": ["--restart-in-new-sandbox", *arguments],
                        "offer": "1",
                    }
                )
            require(observed == expected, "program_starts_mismatch")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        fail(type(error).__name__)
