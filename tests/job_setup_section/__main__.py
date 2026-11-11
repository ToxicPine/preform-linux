"""Verify section summaries, ordered step snapshots and member lifetimes."""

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
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-job-setup-section-") as directory:
        for name, fixture, locale in (
            ("section", "main.qml", "en_US.UTF-8"),
            ("adaptive", "adaptive/main.qml", "en_US.UTF-8"),
            ("locale", "adaptive/main.qml", "de_DE.UTF-8"),
            ("profiles", "profiles/main.qml", "en_US.UTF-8"),
        ):
            root = Path(directory) / name
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        (Path(__file__).resolve().parent / fixture).as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--decimal-point",
                        "," if name == "locale" else ".",
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "LC_ALL": locale,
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
                name,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("job_setup_section", main)
