"""Verify the original printer-type dropdown and native role/selection model."""

import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--screenshot", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    if args.screenshot is not None:
        command += ["--screenshot", str(args.screenshot.resolve())]
    with tempfile.TemporaryDirectory(prefix="preform-printer-types-") as directory:
        root = Path(directory)
        # Upstream filter actions log informational messages. Keep warnings and
        # errors enabled, and fail even an exit-zero run if either is emitted.
        rules = (
            os.environ.get("QT_LOGGING_RULES", "") + ";qml.debug=false;qml.info=false"
        )
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
            "QT_LOGGING_RULES": rules,
        }
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    Path(__file__).with_name("main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                ],
                env=environment,
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "printer_types",
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("job_setup_printer_types", main)
