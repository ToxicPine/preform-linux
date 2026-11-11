"""Verify native volume-menu updates and original desktop metadata."""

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
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    command += ["--vendor-library", str(args.vendor_library.resolve())]
    with tempfile.TemporaryDirectory(prefix="morpfer-volume-menu-") as directory:
        root = Path(directory)
        for file in ("main", "panel"):
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__).with_name(file + ".qml").resolve().as_uri(),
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
                    },
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "project_volume_menu_" + file,
                silent_stderr=True,
            )
        contracts = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::UI::BuildVolumeMenuController"],
            json.loads((root / "contract.json").read_text()),
            superclass="QObject",
        )


if __name__ == "__main__":
    run("project_volume_menu", main)
