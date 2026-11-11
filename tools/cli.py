"""Silent tool entrypoints with stable, structured failure diagnostics."""

from __future__ import annotations

import argparse
import json
import re
import struct
import subprocess
import sys
import traceback
import zlib
from collections.abc import Callable
from pathlib import Path
from typing import NoReturn


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> NoReturn:
        raise ValueError("invalid_arguments")


def run(
    main: Callable[[], None], *, input_errors: tuple[type[Exception], ...] = ()
) -> None:
    errors = (
        OSError,
        subprocess.CalledProcessError,
        ValueError,
        LookupError,
        RuntimeError,
        TypeError,
        AssertionError,
        struct.error,
        zlib.error,
    ) + input_errors
    try:
        main()
        return
    except errors as error:
        if isinstance(error, OSError):
            code = "file_io_error"
            details: dict[str, object] = {
                "errno": error.errno,
                "filename": error.filename,
            }
        elif isinstance(error, subprocess.CalledProcessError):
            code, details = (
                "child_failed",
                {"exit_code": error.returncode, "command": error.cmd},
            )
        else:
            # Binary readers use ValueError for audited layout checks. Only
            # code-shaped messages may become part of the diagnostic.
            message = str(error) if isinstance(error, ValueError) else ""
            code = (
                message
                if re.fullmatch(r"[a-z][a-z0-9_]*", message)
                else "invalid_input"
                if isinstance(error, (ValueError, LookupError))
                else "unexpected_exception"
            )
            details = {
                "type": type(error).__name__,
                "frames": [
                    {
                        "file": frame.filename,
                        "line": frame.lineno,
                        "function": frame.name,
                    }
                    for frame in traceback.extract_tb(error.__traceback__)
                ],
            }
        json.dump(
            {
                "event": "tool_failure",
                "tool": Path(sys.argv[0]).stem,
                "code": code,
                "details": details,
            },
            sys.stderr,
        )
        sys.stderr.write("\n")
        raise SystemExit(1) from None
