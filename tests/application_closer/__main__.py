"""Verify original close signals, canceled and retried quits, and restart requests."""

import configparser
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract

# The status a package launcher advertises, and restarts the package after.
LAUNCHER_STATUS = 75


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    expected = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]["PreForm::PreFormApplicationCloser"]
    root = Path(tempfile.mkdtemp(prefix="morpfer-closer-"))
    try:
        for mode, launcher, restarts in (
            ("normal", False, False),
            ("normal", True, False),
            ("hold", True, False),
            ("cancel", True, False),
            ("retry", True, True),
            ("relaunch", True, True),
            ("twice", True, True),
        ):
            case = mode + ("-launcher" if launcher else "")
            contract = root / (case + "-contract.json")
            command = [str(args.binary.resolve())]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
            command += [
                "--resources",
                str(args.resources.resolve()),
                "--vendor-library",
                str(args.vendor_library.resolve()),
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--test-mode",
                mode,
                "--contract-url",
                contract.as_uri(),
            ]
            environment = os.environ | {
                "PREFORM_CRASH_DSN": "",
                "XDG_CONFIG_HOME": str(root / case / "config"),
                "XDG_DATA_HOME": str(root / case / "data"),
                "XDG_CACHE_HOME": str(root / case / "cache"),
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
            environment.pop("MORPFER_RELAUNCH_STATUS", None)
            if launcher:
                environment["MORPFER_RELAUNCH_STATUS"] = str(LAUNCHER_STATUS)
            checked(
                subprocess.run(
                    command,
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "application_closer_" + case,
                expected_exit=LAUNCHER_STATUS if restarts else 0,
                silent_stderr=True,
            )
            check_contract(expected, json.loads(contract.read_text()))
            # The launcher restarts the package once this process has exited;
            # what the restarted desktop reads must already be stored.
            settings = configparser.ConfigParser(interpolation=None)
            settings.read(root / case / "config/Morpfer/Morpfer.conf")
            if (
                settings.getint(
                    "UiPreferencesRegistry", "embeddedServerPort", fallback=-1
                )
                != 43210
            ):
                raise Failure("settings_not_stored_before_exit", mode=case)
    except Failure as failure:
        failure.details["case_root"] = str(root)
        raise
    else:
        shutil.rmtree(root)


if __name__ == "__main__":
    run("application_closer", main)
