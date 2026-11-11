#!/usr/bin/env python3
"""Record that the application itself started the installed image."""

import json
import os
import sys
from pathlib import Path

try:
    Path(os.environ["PREFORM_TEST_RELAUNCH_RECORD"]).touch()
except (OSError, KeyError) as error:
    json.dump(
        {
            "event": "test_failure",
            "case": "updater_relaunch",
            "code": type(error).__name__,
        },
        sys.stderr,
    )
    sys.stderr.write("\n")
    raise SystemExit(1) from None
