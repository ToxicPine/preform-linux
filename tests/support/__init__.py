"""Silent test entrypoints and structured failure diagnostics."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
import traceback
from collections.abc import Callable
from pathlib import Path
from typing import NoReturn


class Failure(Exception):
    def __init__(self, code: str, **details: object) -> None:
        self.code = code
        self.details = details


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> NoReturn:
        raise Failure("invalid_arguments", arguments=sys.argv[1:])


def checked(
    result: subprocess.CompletedProcess[str],
    step: str,
    *,
    expected_exit: int = 0,
    silent_stderr: bool = False,
) -> str:
    if (
        result.returncode != expected_exit
        or result.stdout
        or (silent_stderr and result.stderr)
    ):
        directory = Path(tempfile.mkdtemp(prefix=f"preform-test-{Path(step).name}-"))
        (directory / "stdout").write_text(result.stdout or "")
        (directory / "stderr").write_text(result.stderr or "")
        raise Failure(
            "child_failed"
            if result.returncode != expected_exit
            else "unexpected_stdout"
            if result.stdout
            else "unexpected_stderr",
            step=step,
            exit_code=result.returncode,
            expected_exit_code=expected_exit,
            diagnostics=str(directory),
        )
    return result.stderr or ""


def run(case: str, main: Callable[[], None]) -> None:
    try:
        main()
        return
    except Failure as error:
        code, details = error.code, error.details
    except subprocess.TimeoutExpired as error:
        code, details = "timeout", {"command": error.cmd, "seconds": error.timeout}
    except OSError as error:
        code, details = (
            "file_io_error",
            {"errno": error.errno, "filename": error.filename},
        )
    except (ValueError, LookupError, RuntimeError, TypeError, AssertionError) as error:
        code, details = (
            "unexpected_exception",
            {
                "type": type(error).__name__,
                "frames": [
                    {
                        "file": frame.filename,
                        "line": frame.lineno,
                        "function": frame.name,
                    }
                    for frame in traceback.extract_tb(error.__traceback__)
                ],
            },
        )
    json.dump(
        {"event": "test_failure", "case": case, "code": code, "details": details},
        sys.stderr,
    )
    sys.stderr.write("\n")
    raise SystemExit(1)
