"""Compare the public controller with pinned Mac metadata and exercise real SDK calls."""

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
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    name = "PreForm::PrintSettings::Editor::PrintSettingsEditorController"
    expected = json.loads(
        args.resources.resolve().with_name("desktop-contracts.json").read_text()
    )["classes"][name]
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-controller-") as directory:
        root = Path(directory)
        (root / "library").mkdir()
        for mode in ("normal", "reject_private", "reject_algorithm"):
            stderr = checked(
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
                        "--mode",
                        mode,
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
                    },
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                f"editor_controller_{mode}",
                expected_exit=0 if mode == "normal" else 1,
            )
            records = [json.loads(line) for line in stderr.splitlines()]
            operations = (
                ["qml_exportPrintSetting", "qml_importPrintSetting"]
                if mode == "normal"
                else [
                    "qml_editPrivateFields"
                    if mode == "reject_private"
                    else "qml_editAlgorithmProfilePrivateFields"
                ]
            )
            code = (
                "native_operation_failed"
                if mode == "normal"
                else "private_settings_unavailable"
            )
            wanted = [
                {
                    "event": "editor_operation_failed",
                    "operation": operation,
                    "code": code,
                }
                for operation in operations
            ]
            if records != wanted:
                raise Failure(
                    "controller_diagnostics_mismatch",
                    mode=mode,
                    expected=wanted,
                    actual=records,
                )
            if mode != "normal":
                continue
            actual = json.loads((root / "contract.json").read_text())
            check_contract(expected, actual)
            enumeration = actual["enum"]
            if enumeration != {
                "keys": expected["enums"][0]["values"],
                "scope": name,
                "owner": name,
                "flags": 0x114,
                "size": 4,
                "underlying": 3,
            }:
                raise Failure("controller_enum_mismatch", actual=enumeration)


if __name__ == "__main__":
    run("editor_controller", main)
