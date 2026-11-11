"""Verify the original empty information model without requiring the SDK."""

import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-empty-device-info-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    Path(__file__).with_name("main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    *(
                        ["--vendor-library", str(args.vendor_library.resolve())]
                        if args.vendor_library is not None
                        else []
                    ),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                    "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                    + ";qml.debug=false;qml.info=false",
                },
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "information",
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("job_setup_empty_device_info", main)
