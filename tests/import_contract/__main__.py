"""Compare the desktop mesh-import controller with the pinned Mac Qt contract."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    args = parser.parse_args()
    expected = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]["PreForm::LibPreForm::QmlImportSTLOBJState"]
    with tempfile.TemporaryDirectory(prefix="morpfer-import-contract-") as directory:
        root = Path(directory)
        command = [str(args.binary.resolve())]
        if args.runner:
            command.insert(0, str(args.runner.resolve()))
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
                    "--contract",
                    root.joinpath("contract.json").as_uri(),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "QML_IMPORT_PATH": str(args.fixture_root.resolve())
                    + os.pathsep
                    + os.environ.get("QML_IMPORT_PATH", ""),
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                },
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "import_contract",
            silent_stderr=True,
        )
        actual = json.loads(root.joinpath("contract.json").read_text())
        check_contract(
            expected,
            actual,
            type_aliases={"Core::QmlScene*": "PreForm::Core::QmlScene*"},
        )
        for key, value in {
            "argument_names": [
                method["argument_names"] for method in expected["methods"]
            ],
            "enums": expected["enums"],
            "callback": {
                "signature": "on_Task_returning(PreForm::Task::I_Task::ReturnStatus)",
                "flags": 8,
            },
            "unresolved_types": [],
            "enum_type_resolved": True,
            "enum_key": "Idle",
            "enum_value": 0,
        }.items():
            if actual[key] != value:
                raise Failure(
                    "qt_import_contract_mismatch",
                    field=key,
                    expected=value,
                    actual=actual[key],
                )


if __name__ == "__main__":
    run("import_contract", main)
