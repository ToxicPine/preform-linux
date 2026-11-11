"""Verify orientation choices, original Qt contracts, degree controls and model lifetimes."""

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
    with tempfile.TemporaryDirectory(
        prefix="preform-job-setup-orientation-"
    ) as directory:
        root = Path(directory)
        for qml, sdk in (("no_sdk/main.qml", False), ("main.qml", True)):
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        (Path(__file__).parent / qml).resolve().as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        *(
                            ["--vendor-library", str(args.vendor_library.resolve())]
                            if sdk
                            else []
                        ),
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
                    timeout=420,
                    check=False,
                ),
                "job_setup_orientation_" + qml,
                silent_stderr=True,
            )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, filename, superclass in (
            ("OrientationStep", "step", "PreForm::UI::JobSetup::BaseJobSetupStep"),
            ("GenericJobSetupSelectionModelBase", "selection", "QObject"),
            ("JobSetupCardModel", "card", "QObject"),
        ):
            check_contract(
                contracts["PreForm::UI::JobSetup::" + name],
                json.loads((root / (filename + ".json")).read_text()),
                superclass=superclass,
            )


if __name__ == "__main__":
    run("job_setup_orientation", main)
