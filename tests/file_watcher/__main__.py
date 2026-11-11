"""Exercise the Qt/Zig watcher against real file writes and atomic replacements."""

from __future__ import annotations

import json
import os
import selectors
import subprocess
import tempfile
import time
from pathlib import Path

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="preform-watcher-") as directory:
        source = Path(directory) / "source model.stl"
        source.write_bytes(b"initial")
        process = subprocess.Popen(
            [
                str(args.binary.resolve()),
                "--resources",
                str(args.resources.resolve()),
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--test-source",
                str(source),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        assert process.stderr is not None
        output: list[str] = []
        actions: list[str] = []
        deadline = time.monotonic() + 30
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(process.stderr, selectors.EVENT_READ)
                while process.poll() is None:
                    if time.monotonic() >= deadline:
                        raise Failure("watcher_timeout")
                    if not selector.select(timeout=1):
                        continue
                    line = process.stderr.readline()
                    if not line:
                        break
                    output.append(line)
                    if not line.startswith("info: {"):
                        continue
                    message = json.loads(line.removeprefix("info: "))
                    action = message["action"]
                    actions.append(action)
                    match action:
                        case "replace":
                            replacement = source.with_suffix(".replacement")
                            replacement.write_bytes(b"atomic replacement")
                            os.replace(replacement, source)
                        case "write":
                            source.write_bytes(b"edited after atomic replacement")
                        case "unwatched":
                            source.write_bytes(b"removed models should not be notified")
                        case _:
                            raise Failure("unknown_watcher_action", action=action)
            stdout, remaining = process.communicate(timeout=5)
            output.append(remaining)
            checked(
                subprocess.CompletedProcess(
                    process.args, process.wait(), stdout, "".join(output)
                ),
                "file-watcher",
            )
            if actions != ["replace", "write", "unwatched"]:
                raise Failure("watcher_actions_mismatch", actions=actions)
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


if __name__ == "__main__":
    run_case("file_watcher", main)
