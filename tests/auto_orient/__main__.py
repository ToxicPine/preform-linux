"""Verify the SDK AutoOrient factory, real mesh tasks and result contracts."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract
from tests.translation.__main__ import fixture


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
    with tempfile.TemporaryDirectory(prefix="preform-auto-orient-") as directory:
        root = Path(directory)
        source, _ = fixture(args.reader_url, root, "sla")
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
                    "--test-root",
                    root.as_uri() + "/",
                    "--source-url",
                    source.as_uri(),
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
                timeout=240,
                check=False,
            ),
            "auto_orient_native",
        )
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, file in (
            ("AutoOrientTaskFactory", "factory"),
            ("U_AutoOrientResult", "future"),
            ("AutoOrientResult", "result"),
        ):
            check_contract(
                expected["PreForm::AutoOrient::" + name],
                json.loads((root / (file + ".json")).read_text()),
                # Qt reflection resolves the MOC-local pointer spelling to
                # its registered metatype's fully qualified C++ name.
                type_aliases={
                    "AutoOrientResult*": "PreForm::AutoOrient::AutoOrientResult*"
                },
            )


if __name__ == "__main__":
    run("auto_orient", main)
