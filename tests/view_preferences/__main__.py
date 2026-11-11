"""Verify view defaults, notifications, persistent keys and native Qt contracts."""

import configparser
import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


class Settings(configparser.ConfigParser):
    def optionxform(self, optionstr: str) -> str:
        return optionstr


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-view-preferences-") as directory:
        root = Path(directory)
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
        for mode in ("write", "read"):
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
                        "--mode",
                        mode,
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "view_preferences_" + mode,
                silent_stderr=True,
            )
        path = root / "config/Morpfer/Morpfer.conf"
        if not path.is_file():
            raise Failure("settings_missing")
        settings = Settings()
        try:
            settings.read(path)
        except configparser.Error as error:
            raise Failure("settings_parse_failed", type=type(error).__name__) from None
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        expected = contracts["PreForm::LibPreForm::LibPreFormPreferencesRegistry"]
        check_contract(expected, json.loads((root / "contract.json").read_text()))
        if "PreferencesRegistry" not in settings:
            raise Failure("settings_group_missing")
        values = dict(settings["PreferencesRegistry"])
        if values != {entry["name"]: "false" for entry in expected["properties"]}:
            raise Failure("settings_keys_or_values", actual=values)


if __name__ == "__main__":
    run("view_preferences", main)
