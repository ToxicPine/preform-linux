"""Verify dental banner reflection, restart persistence, pointer events and URL routing."""

import configparser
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
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    contracts = json.loads(
        args.resources.resolve().with_name("desktop-contracts.json").read_text()
    )["classes"]
    with tempfile.TemporaryDirectory(prefix="preform-dental-banner-") as directory:
        root = Path(directory)
        for group, qml, sdk, modes in (
            ("backend", "state.qml", False, ("behavior", "persisted")),
            ("view", "main.qml", True, ("close", "never", "hidden")),
        ):
            target = root / group
            target.mkdir()
            for mode in modes:
                checked(
                    subprocess.run(
                        [
                            *command,
                            "--qml",
                            Path(__file__).with_name(qml).resolve().as_uri(),
                            "--resources",
                            str(args.resources.resolve()),
                            *(
                                ["--vendor-library", str(args.vendor_library.resolve())]
                                if sdk
                                else []
                            ),
                            "--test-root",
                            target.as_uri() + "/",
                            "--mode",
                            mode,
                        ],
                        env=os.environ
                        | {
                            "PREFORM_CRASH_DSN": "",
                            "XDG_CONFIG_HOME": str(target / "config"),
                            "XDG_DATA_HOME": str(target / "data"),
                            "XDG_CACHE_HOME": str(target / "cache"),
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
                        timeout=300,
                        check=False,
                    ),
                    "dental_banner_" + group + "_" + mode,
                    silent_stderr=True,
                )
            path = target / "config/Formlabs/PreForm.conf"
            settings = configparser.ConfigParser()
            try:
                loaded = settings.read(path)
            except configparser.Error as error:
                raise Failure(
                    "banner_preference_parse_failed",
                    type=type(error).__name__,
                    group=group,
                ) from None
            if (
                not loaded
                or settings.get("PresetsVisibility", "isVisible", fallback=None)
                != "false"
            ):
                raise Failure("banner_preference_not_persisted", group=group)
        check_contract(
            contracts["PreForm::UI::JobSetup::DentalPresetModalBannerController"],
            json.loads((root / "backend/banner.json").read_text()),
        )


if __name__ == "__main__":
    run("dental_preset_banner", main)
