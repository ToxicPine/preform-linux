"""Verify scan parameters, persisted preferences and real SDK trim/extrusion tasks."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.consent.__main__ import QtSettings
from tests.support import Failure, Parser, checked, run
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
    with tempfile.TemporaryDirectory(prefix="preform-scan-") as directory:
        root = Path(directory)
        source, _ = fixture(args.reader_url, root, "sla")
        environment = os.environ | {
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
        }
        for phase in ("initial", "restore"):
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
                        "--phase",
                        phase,
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                f"scan_to_model_{phase}",
            )
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, file in (
            ("PreForm::ModelEditUtils::QmlScanToModelParams", "params.json"),
            ("PreForm::LibPreForm::ScanToModelRegistry", "registry.json"),
        ):
            check_contract(expected[name], json.loads((root / file).read_text()))
        profiles = list((root / "config").rglob("*.conf"))
        if len(profiles) != 1:
            raise Failure("settings_file_count", count=len(profiles))
        settings = QtSettings(interpolation=None)
        settings.read(profiles[0])
        if settings.getfloat("ScanToModelRegistry", "extrudeDistance_mm") != 6.25:
            raise Failure("distance_storage_key")


if __name__ == "__main__":
    run("scan_to_model", main)
