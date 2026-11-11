"""Verify restart completion: launcher statuses and the successor that waits for exit."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import TypedDict

from tests.support import Failure, Parser, checked, run

FIRST_EXIT = 3
ARGUMENTS = ["", "two words", "--", "--resources", "λ.form"]


class Report(TypedDict):
    pid: int
    arguments: list[str]
    kept_variable: str | None
    inherited_descriptor_open: bool
    predecessor_exited: bool


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--zig", default="zig")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix="morpfer-relaunch-") as directory:
        work = Path(directory)
        probe = work / "probe"
        checked(
            subprocess.run(
                [
                    args.zig,
                    "build-exe",
                    "--cache-dir",
                    str(work / "cache"),
                    "--dep",
                    "relaunch",
                    "-Mroot=" + str(Path(__file__).with_name("main.zig")),
                    "-Mrelaunch=" + str(root / "src/app/relaunch.zig"),
                    "-femit-bin=" + str(probe),
                ],
                capture_output=True,
                text=True,
                check=False,
                timeout=300,
            ),
            "build",
        )
        environment = {
            name: value
            for name, value in os.environ.items()
            if name != "MORPFER_RELAUNCH_STATUS"
        } | {"RELAUNCH_TEST_KEPT": "kept value"}
        inherited, other_end = os.pipe()
        os.set_inheritable(inherited, True)

        def start(
            case: str, command: list[str], launcher: str | None = None
        ) -> tuple[subprocess.CompletedProcess[str], list[Report]]:
            # Output ends when every process sharing it has exited. The first
            # process stays unreaped until then, as under a slow parent.
            result = subprocess.run(
                command,
                env=environment
                | ({} if launcher is None else {"MORPFER_RELAUNCH_STATUS": launcher}),
                pass_fds=(inherited,),
                capture_output=True,
                text=True,
                check=False,
                timeout=60,
            )
            reports: list[Report] = [
                json.loads(line) for line in result.stdout.splitlines()
            ]
            if any(report["kept_variable"] != "kept value" for report in reports):
                raise Failure("environment_not_kept", mode=case, reports=reports)
            return result, reports

        try:
            for case, mode, launcher, expected_exit, restarts in (
                ("quit", "exit", None, FIRST_EXIT, False),
                ("quit_under_launcher", "exit", "75", FIRST_EXIT, False),
                ("launcher", "restart", "75", 75, False),
                ("successor", "restart", None, FIRST_EXIT, True),
                # Only a launcher's usable status hands the restart to it.
                ("zero_status", "restart", "0", FIRST_EXIT, True),
                ("named_status", "restart", "restart", FIRST_EXIT, True),
                ("wide_status", "restart", "256", FIRST_EXIT, True),
            ):
                command = [
                    str(probe),
                    str(work / (case + ".started")),
                    mode,
                    str(inherited),
                    *ARGUMENTS,
                ]
                result, reports = start(case, command, launcher)
                expected = [
                    {
                        "arguments": command[1:],
                        "inherited_descriptor_open": True,
                        "predecessor_exited": False,
                    }
                ]
                if restarts:
                    # The successor starts as the first process was started,
                    # after its exit and without the descriptors it held.
                    expected.append(
                        {
                            "arguments": command[1:],
                            "inherited_descriptor_open": False,
                            "predecessor_exited": True,
                        }
                    )
                if (
                    result.returncode != expected_exit
                    or result.stderr
                    or [
                        {
                            "arguments": report["arguments"][1:],
                            "inherited_descriptor_open": report[
                                "inherited_descriptor_open"
                            ],
                            "predecessor_exited": report["predecessor_exited"],
                        }
                        for report in reports
                    ]
                    != expected
                    or len({report["pid"] for report in reports}) != len(reports)
                ):
                    raise Failure(
                        "restart_completion_mismatch",
                        mode=case,
                        exit_code=result.returncode,
                        reports=reports,
                        stderr=result.stderr,
                    )
            # A successor whose predecessor is already gone starts at once.
            gone = subprocess.Popen([sys.executable, "-c", ""])
            gone.wait(timeout=60)
            command = [str(work / "orphan.started"), "exit", str(inherited)]
            result, reports = start(
                "orphan",
                [str(probe), "--restart-after-exit-of", str(gone.pid), *command],
            )
            if (
                result.returncode != FIRST_EXIT
                or result.stderr
                or len(reports) != 1
                or reports[0]["arguments"][1:] != command
                or reports[0]["inherited_descriptor_open"]
            ):
                raise Failure("orphan_successor_mismatch", reports=reports)
            result, reports = start(
                "unnamed", [str(probe), "--restart-after-exit-of", "process", *command]
            )
            if (
                result.returncode != 1
                or reports
                or json.loads(result.stderr)
                != {"event": "relaunch_failed", "code": "InvalidCharacter"}
            ):
                raise Failure("unnamed_predecessor_mismatch", stderr=result.stderr)
            # An executable removed while it runs cannot be started again.
            removed = work / "removed-probe"
            shutil.copy2(probe, removed)
            with subprocess.Popen(
                [
                    str(removed),
                    str(work / "removed.started"),
                    "restart-after-input",
                    str(inherited),
                ],
                env=environment,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            ) as child:
                if child.stdout is None or not child.stdout.readline():
                    raise Failure("probe_report_missing")
                removed.unlink()
                _, diagnostic = child.communicate("\n", timeout=60)
            if child.returncode != 1 or json.loads(diagnostic) != {
                "event": "relaunch_failed",
                "code": "FileNotFound",
            }:
                raise Failure(
                    "successor_failure_mismatch",
                    exit_code=child.returncode,
                    stderr=diagnostic,
                )
        finally:
            os.close(inherited)
            os.close(other_end)


if __name__ == "__main__":
    run("relaunch", main)
