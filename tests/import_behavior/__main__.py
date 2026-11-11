"""Verify Mac import priorities, native mode combinations and late configuration."""

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--binary", type=Path)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path)
    parser.add_argument("--vendor-library", type=Path)
    args = parser.parse_args()
    assets = Path(__file__).parent
    source = assets.resolve().parents[1] / "src/import/behavior.zig"
    with tempfile.TemporaryDirectory(prefix="morpfer-import-behavior-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [
                    args.zig,
                    "run",
                    "--cache-dir",
                    str(root / "zig-cache"),
                    "--dep",
                    "import_behavior",
                    "-Mroot=" + str(assets / "main.zig"),
                    "-Mimport_behavior=" + str(source),
                ],
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "import_behavior_decisions",
            silent_stderr=True,
        )
        if args.binary is None:
            return
        if args.resources is None or args.vendor_library is None:
            raise Failure("missing_native_import_arguments")
        complete, broken, _, invalid = fixtures(root, 10)
        multibody = root / "source.3mf"
        shutil.copyfile(assets / "multibody/source.3mf", multibody)
        oracle = json.loads(assets.joinpath("expected.json").read_text())
        command = [str(args.binary.resolve())]
        if args.runner:
            command.insert(0, str(args.runner.resolve()))
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    assets.joinpath("main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--complete-url",
                    complete.as_uri(),
                    "--broken-url",
                    broken.as_uri(),
                    "--invalid-url",
                    invalid.as_uri(),
                    "--multi-url",
                    multibody.as_uri(),
                    "--oracle",
                    json.dumps(oracle, separators=(",", ":")),
                ],
                env=os.environ
                | {
                    "PREFORM_CRASH_DSN": "",
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                },
                capture_output=True,
                text=True,
                timeout=240,
                check=False,
            ),
            "import_behavior_native",
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("import_behavior", main)
