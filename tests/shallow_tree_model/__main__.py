"""Verify original tree reflection, UUID expansion and native model lifetime."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-tree-model-") as directory:
        root = Path(directory)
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
                    + ";qml.debug=false;qml.info=false",
                },
                capture_output=True,
                text=True,
                timeout=150,
                check=False,
            ),
            "shallow_tree_model",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, filename, superclass in (
            (
                "PreForm::PartCostEstimation::ModelStatisticsListModel",
                "report.json",
                "PreForm::QtUtils::ShallowTreeViewModel",
            ),
            (
                "PreForm::QtUtils::ShallowTreeViewModel",
                "tree.json",
                "PreForm::QtUtils::AssignableListModel",
            ),
            (
                "PreForm::QtUtils::AssignableListModel",
                "assignable.json",
                "QAbstractListModel",
            ),
        ):
            check_contract(
                contracts[name],
                json.loads((root / filename).read_text()),
                superclass=superclass,
            )


if __name__ == "__main__":
    run("shallow_tree_model", main)
