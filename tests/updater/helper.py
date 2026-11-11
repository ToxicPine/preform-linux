#!/usr/bin/env python3
"""Controlled subprocess boundary for the updater integration case."""

import json
import os
import sys
import time
from pathlib import Path


def main() -> None:
    record = Path(os.environ["PREFORM_TEST_UPDATER_RECORD"])
    with record.open("a") as stream:
        stream.write(json.dumps({"arguments": sys.argv[1:]}) + "\n")
    endpoint = os.environ.get("PREFORM_TEST_UPDATER_URL")
    if endpoint:
        tool = os.environ["PREFORM_TEST_UPDATER_TOOL"]
        os.execv(tool, [tool, "--update-info", "zsync|" + endpoint, *sys.argv[1:]])
    plan = Path(os.environ["PREFORM_TEST_UPDATER_PLAN"])
    steps = json.loads(plan.read_text())
    if not steps:
        raise SystemExit(51)
    step, *remaining = steps
    plan.write_text(json.dumps(remaining))
    if sys.argv[1] != step["operation"]:
        raise SystemExit(50)
    time.sleep(0.1)
    raise SystemExit(step["exit_code"])


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        json.dump(
            {
                "event": "test_failure",
                "case": "updater_helper",
                "code": type(error).__name__,
            },
            sys.stderr,
        )
        sys.stderr.write("\n")
        raise SystemExit(52) from None
