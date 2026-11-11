"""Verify native per-volume snapshots, printer capabilities and ownership."""

import os
import subprocess
import tempfile
from pathlib import Path
from typing import Literal

from tests.models_list.__main__ import fixture as model_fixture
from tests.support import Parser, checked, run
from tests.translation.__main__ import Technology, fixture


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    cases: tuple[Technology | Literal["labels", "cage", "tools"], ...] = (
        "sls",
        "sla",
        "labels",
        "cage",
        "tools",
    )
    for technology in cases:
        with tempfile.TemporaryDirectory(
            prefix=f"morpfer-project-snapshot-{technology}-"
        ) as directory:
            root = Path(directory)
            if technology == "sls" or technology == "sla" or technology == "tools":
                source, _ = fixture(
                    args.reader_url,
                    root,
                    "sla" if technology == "tools" else technology,
                )
                qml_file = "tools.qml" if technology == "tools" else "main.qml"
            else:
                source = model_fixture(args.reader_url, technology, root)
                qml_file = "items.qml"
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name(qml_file).resolve().as_uri(),
                        "--source-url",
                        source.as_uri(),
                        "--technology",
                        technology,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                        "QML_IMPORT_PATH": os.pathsep.join(
                            filter(
                                None,
                                (
                                    str(args.fixture_root.resolve()),
                                    os.environ.get("QML_IMPORT_PATH"),
                                ),
                            )
                        ),
                        "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                        + ";qml.info=false;*.info=false",
                    },
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                "project_snapshot_" + technology,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("project_snapshot", main)
