"""Verify live native cage settings, task execution, undo/redo and original controls."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.models_list.__main__ import fixture
from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract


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
    with tempfile.TemporaryDirectory(prefix="morpfer-part-cage-") as directory:
        root = Path(directory)
        source = fixture(args.reader_url, "part", root)
        checked(
            subprocess.run(
                [
                    *command,
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--qml",
                    Path(__file__).with_name("main.qml").resolve().as_uri(),
                    "--source-url",
                    source.as_uri(),
                    "--test-root",
                    root.as_uri() + "/",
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
            "part_cage",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        for file, name in (
            ("controller", "PreForm::PartCage::PartCageController"),
            ("cage_factory", "PreForm::PartCage::PartCageTaskFactory"),
            ("layout_factory", "PreForm::AutoLayout::AutoLayoutTaskFactory"),
        ):
            check_contract(
                contracts[name],
                json.loads((root / (file + ".json")).read_text()),
                superclass="QObject",
            )


if __name__ == "__main__":
    run("part_cage", main)
